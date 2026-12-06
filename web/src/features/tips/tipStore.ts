import { createStoredValue } from '../../platform/storage'
import { APP_TIPS, type TipName } from '../../usage/events'
import { TIP_KEY_PREFIX, TIP_RULES, tipStorageKey } from './tips'

/** Which tips a user has unlocked, and which have shown or been learned, so they never show again. */
interface TipRecord {
  unlocked: TipName[]
  done: TipName[]
}

/** One user's tips in this browser, kept in localStorage and in memory when storage fails. */
export interface TipStore {
  /** Whether `name` may still show: unlocked, and neither shown nor learned. */
  isEligible(name: TipName): boolean
  unlock(name: TipName): void
  /** Ends `name` for good, once it has shown or the person has done what it teaches. */
  markDone(name: TipName): void
  /** Calls `listener` after each change. Returns the unsubscribe. */
  subscribe(listener: () => void): () => void
  /** Re-reads the record, for a change another tab made, so a tip it showed never shows here. */
  reload(): void
}

// Console warnings reach error reports, which never carry a user ID.
const LOG_KEY = `${TIP_KEY_PREFIX}<user>`

function warn(action: string, caught: unknown) {
  console.warn(`tips: could not ${action} the storage key ${LOG_KEY}`, caught)
}

const isTipName = (value: unknown): value is TipName =>
  (APP_TIPS as readonly unknown[]).includes(value)

function parseRecord(stored: string): TipRecord {
  let value: unknown
  try {
    value = JSON.parse(stored)
  } catch (caught) {
    if (!(caught instanceof SyntaxError)) throw caught
    warn('parse', caught)
    return { unlocked: [], done: [] }
  }
  const record = value as Partial<Record<keyof TipRecord, unknown>> | null
  if (
    typeof record !== 'object' ||
    record === null ||
    !Array.isArray(record.unlocked) ||
    !Array.isArray(record.done)
  ) {
    warn('read', `${stored}, expected { unlocked: string[]; done: string[] }`)
    return { unlocked: [], done: [] }
  }
  return { unlocked: record.unlocked.filter(isTipName), done: record.done.filter(isTipName) }
}

/** Open the tip record of `userId`, read once and written through on every change. */
export function createTipStore(userId: string): TipStore {
  const key = tipStorageKey(userId)
  const record = createStoredValue<TipRecord>({
    key,
    parse: (stored) => (stored === null ? { unlocked: [], done: [] } : parseRecord(stored)),
    serialize: JSON.stringify,
    logKey: LOG_KEY,
  })

  const add = (list: keyof TipRecord, name: TipName) => {
    const current = record.get()
    if (current[list].includes(name)) return
    record.set({ ...current, [list]: [...current[list], name] })
  }

  return {
    isEligible: (name) => {
      const { unlocked, done } = record.get()
      return (
        (TIP_RULES[name].unlockedFromStart === true || unlocked.includes(name)) &&
        !done.includes(name)
      )
    },
    unlock: (name) => add('unlocked', name),
    markDone: (name) => add('done', name),
    subscribe: record.subscribe,
    reload: record.reload,
  }
}
