import { runsStandalone } from './installOffer'

/** Bytes this origin can still store, or null when the browser does not say. */
export async function storageHeadroom(): Promise<number | null> {
  try {
    const estimate = await navigator.storage?.estimate?.()
    if (estimate?.quota === undefined || estimate.usage === undefined) return null
    return Math.max(0, estimate.quota - estimate.usage)
  } catch {
    return null
  }
}

/** Too little room on this device for a write the app plans, found before the browser refuses
 * it. The message is the text the person sees. */
export class InsufficientStorageError extends Error {
  override readonly name = 'InsufficientStorageError'
}

/** Whether `error` is the browser refusing a write for lack of storage. Dexie reports a quota
 * failure that aborted its transaction as an AbortError whose `inner` is the quota error. */
export function isQuotaError(error: unknown): boolean {
  for (let e = error, depth = 0; e && depth < 4; depth++) {
    if ((e as { name?: unknown }).name === 'QuotaExceededError') return true
    e = (e as { inner?: unknown }).inner
  }
  return false
}

export type StorageArea = 'local' | 'session'

// Private mode or blocked storage throws on access, even on touching the area itself, and a
// browser with storage turned off, such as Firefox, holds null in its place. Outside a browser,
// such as an end-to-end spec importing app copy into Node, the area is not defined at all.
const areaOf = (area: StorageArea): Storage | null =>
  (area === 'local' ? globalThis.localStorage : globalThis.sessionStorage) ?? null

// Each area and key warns once, since a screen can read a blocked key on every render.
const warnedKeys = new Set<string>()

/** Forget which keys have warned, so each test starts with none. */
export function resetStorageWarningsForTest(): void {
  warnedKeys.clear()
}

function warnStorageFailure(
  action: string,
  key: string,
  area: StorageArea,
  cause: unknown,
  logKey: string,
) {
  const id = `${area}:${key}`
  if (warnedKeys.has(id)) return
  warnedKeys.add(id)
  console.warn(
    `storage: could not ${action} the ${area} storage key ${logKey}, expected the browser to allow it`,
    cause,
  )
}

/** Let anything but a storage failure, a DOMException, reach the caller. */
function rethrowUnlessStorageError(caught: unknown): void {
  if (!(caught instanceof DOMException)) throw caught
}

const UNAVAILABLE = 'storage is turned off'

/**
 * The raw value under `key`, or null when it is unset or storage is blocked or turned off.
 * `logKey` names the key in a warning: console warnings reach error reports, so a key that ends
 * in a user ID passes a form without it.
 */
export function readStored(
  key: string,
  area: StorageArea = 'local',
  logKey: string = key,
): string | null {
  try {
    const storage = areaOf(area)
    if (storage === null) {
      warnStorageFailure('read', key, area, UNAVAILABLE, logKey)
      return null
    }
    return storage.getItem(key)
  } catch (caught) {
    rethrowUnlessStorageError(caught)
    warnStorageFailure('read', key, area, caught, logKey)
    return null
  }
}

/**
 * Stores `value` under `key`, or removes the key for null. Blocked or turned-off storage drops
 * the write, so a caller that must keep the value for this page holds it in memory, as
 * `createStoredValue` does. Returns whether storage took the change, for a caller that acts only
 * on a kept write. `logKey` is as for `readStored`.
 */
export function writeStored(
  key: string,
  value: string | null,
  area: StorageArea = 'local',
  logKey: string = key,
): boolean {
  const action = value === null ? 'remove' : 'write'
  try {
    const storage = areaOf(area)
    if (storage === null) {
      warnStorageFailure(action, key, area, UNAVAILABLE, logKey)
      return false
    }
    if (value === null) storage.removeItem(key)
    else storage.setItem(key, value)
    return true
  } catch (caught) {
    rethrowUnlessStorageError(caught)
    warnStorageFailure(action, key, area, caught, logKey)
    return false
  }
}

export interface StoredValue<T> {
  get: () => T
  set: (value: T) => void
  subscribe: (listener: () => void) => () => void
  /** Re-reads storage and tells subscribers, for a write another tab made. */
  reload: () => void
}

/**
 * A per-device choice kept in storage, for `useSyncExternalStore`. Storage is read once; after
 * that memory is what the screen shows, so a choice made while storage is blocked still holds
 * until the page reloads. `parse` turns a raw value, null when unset, into a valid one.
 */
export function createStoredValue<T>({
  key,
  parse,
  serialize,
  area = 'local',
  logKey = key,
}: {
  key: string
  parse: (raw: string | null) => T
  serialize: (value: T) => string
  area?: StorageArea
  /** As for `readStored`. */
  logKey?: string
}): StoredValue<T> {
  const read = () => parse(readStored(key, area, logKey))
  let current: { value: T } | undefined
  const listeners = new Set<() => void>()
  const notify = () => {
    for (const listener of listeners) listener()
  }
  return {
    get: () => (current ??= { value: read() }).value,
    set: (value) => {
      current = { value }
      writeStored(key, serialize(value), area, logKey)
      notify()
    },
    subscribe: (listener) => {
      listeners.add(listener)
      return () => void listeners.delete(listener)
    },
    reload: () => {
      current = { value: read() }
      notify()
    },
  }
}

export interface StoredFlag {
  isSet: (userId: string) => boolean
  /** Returns whether storage took the change. */
  set: (userId: string) => boolean
  /** Returns whether storage took the change. */
  clear: (userId: string) => boolean
  /**
   * Hears each change made in this tab that storage took, and each change another tab of this
   * origin made. Returns the unsubscribe.
   */
  subscribe: (listener: () => void) => () => void
}

const FLAG_SET_VALUE = '1'

/**
 * A per-user yes or no kept in local storage under `prefix` and the user ID, such as whether a
 * one-time prompt still waits. Blocked or turned-off storage reads as unset and drops a change.
 */
export function createStoredFlag(prefix: string): StoredFlag {
  const keyFor = (userId: string) => `${prefix}${userId}`
  const logKey = `${prefix}<user>`
  const listeners = new Set<() => void>()
  const write = (userId: string, value: string | null) => {
    const kept = writeStored(keyFor(userId), value, 'local', logKey)
    if (kept) for (const listener of listeners) listener()
    return kept
  }
  return {
    isSet: (userId) => readStored(keyFor(userId), 'local', logKey) === FLAG_SET_VALUE,
    set: (userId) => write(userId, FLAG_SET_VALUE),
    clear: (userId) => write(userId, null),
    subscribe: (listener) => {
      listeners.add(listener)
      // The storage event never fires in the tab that wrote, so this tab's changes still come
      // through `write`.
      const onOtherTab = (event: StorageEvent) => {
        if (event.key === null || event.key.startsWith(prefix)) listener()
      }
      window.addEventListener('storage', onOtherTab)
      return () => {
        listeners.delete(listener)
        window.removeEventListener('storage', onOtherTab)
      }
    },
  }
}

/**
 * Runs `onWrite` when another tab of this origin writes one of `keys` to local storage, or
 * clears it. The storage event never fires in the tab that wrote. Returns the teardown.
 */
export function onOtherTabWrite(keys: readonly string[], onWrite: () => void): () => void {
  const listener = (event: StorageEvent) => {
    if (event.key === null || keys.includes(event.key)) onWrite()
  }
  window.addEventListener('storage', listener)
  return () => window.removeEventListener('storage', listener)
}

const PERSIST_DECLINED_KEY = 'crosstune.persistDeclined'
// Installing the app is a new choice for the person, so the installed app keeps its own refusal
// and asks once even after a refusal in a browser tab.
const PERSIST_DECLINED_INSTALLED_KEY = 'crosstune.persistDeclinedInstalled'
const askListeners = new Set<() => void>()
let declinedThisPageLoad = false

/**
 * Whether the browser asks the person before it keeps storage. Firefox shows a prompt; every
 * other browser decides alone, from how the person uses the site. Firefox on iOS is WebKit and
 * does not say Firefox/.
 */
function promptsToKeepStorage(): boolean {
  return /\bFirefox\//.test(navigator.userAgent)
}

/**
 * Ask the browser to keep this origin's storage out of eviction, once a recording or import is
 * saved and there is something to protect. Never call it at page load: Firefox prompts the
 * person. A Firefox refusal is the person's, so it is saved and that context, a browser tab or
 * the installed app, is never asked again. Any other browser refuses without asking anyone and
 * may agree later, so it is asked again on a save in a later page load, at most once per load.
 * Returns whether the browser keeps the storage.
 */
export async function askToKeepStorage(): Promise<boolean> {
  const prompts = promptsToKeepStorage()
  const declinedKey = runsStandalone() ? PERSIST_DECLINED_INSTALLED_KEY : PERSIST_DECLINED_KEY
  if (prompts ? readStored(declinedKey) !== null : declinedThisPageLoad) return false
  let kept: boolean
  try {
    kept = (await navigator.storage?.persist?.()) ?? false
  } catch (caught) {
    console.warn('storage: could not ask the browser to keep storage, expected an answer', caught)
    return false
  }
  if (!kept) {
    if (prompts) writeStored(declinedKey, '1')
    else declinedThisPageLoad = true
  }
  for (const listener of askListeners) listener()
  return kept
}

/** Hears each answer the browser gives to `askToKeepStorage`. Returns the unsubscribe. */
export function onStorageAsked(listener: () => void): () => void {
  askListeners.add(listener)
  return () => void askListeners.delete(listener)
}

/** Whether the browser keeps this origin's storage, or null where it does not say. */
export async function storageIsKept(): Promise<boolean | null> {
  try {
    return (await navigator.storage?.persisted?.()) ?? null
  } catch (caught) {
    console.warn(
      'storage: could not read whether the browser keeps storage, expected an answer',
      caught,
    )
    return null
  }
}
