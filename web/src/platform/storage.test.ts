import { afterEach, describe, expect, it, onTestFinished, vi } from 'vitest'
import {
  askToKeepStorage,
  createStoredFlag,
  createStoredValue,
  onOtherTabWrite,
  readStored,
  writeStored,
} from './storage'

const KEY = 'crosstune.test.value'

function blockStorage(): void {
  vi.spyOn(Storage.prototype, 'getItem').mockImplementation(() => {
    throw new DOMException('blocked', 'SecurityError')
  })
  vi.spyOn(Storage.prototype, 'setItem').mockImplementation(() => {
    throw new DOMException('blocked', 'SecurityError')
  })
  vi.spyOn(Storage.prototype, 'removeItem').mockImplementation(() => {
    throw new DOMException('blocked', 'SecurityError')
  })
}

function otherTabWrote(key: string | null): void {
  window.dispatchEvent(new StorageEvent('storage', { key }))
}

const numberStore = () =>
  createStoredValue<number>({
    key: KEY,
    parse: (raw) => (raw === null ? 0 : Number(raw)),
    serialize: String,
  })

afterEach(() => {
  localStorage.clear()
})

describe('readStored and writeStored', () => {
  it('round-trips a value in local storage', () => {
    writeStored(KEY, 'a')
    expect(readStored(KEY)).toBe('a')
    expect(localStorage.getItem(KEY)).toBe('a')
  })

  it('uses session storage when asked', () => {
    writeStored(KEY, 'b', 'session')
    expect(sessionStorage.getItem(KEY)).toBe('b')
    expect(readStored(KEY, 'session')).toBe('b')
    expect(readStored(KEY)).toBeNull()
  })

  it('removes the key when written null', () => {
    writeStored(KEY, 'a')
    writeStored(KEY, null)
    expect(localStorage.getItem(KEY)).toBeNull()
  })

  it('reads null, keeps no write, and warns once per area and key when storage is blocked', () => {
    blockStorage()
    const warn = vi.spyOn(console, 'warn').mockImplementation(() => {})
    expect(readStored(KEY)).toBeNull()
    expect(readStored(KEY)).toBeNull()
    expect(writeStored(KEY, 'a')).toBe(false)
    expect(writeStored(KEY, null)).toBe(false)
    expect(readStored(KEY, 'session')).toBeNull()
    expect(warn).toHaveBeenCalledTimes(2)
    expect(warn.mock.calls.every(([message]) => String(message).includes(KEY))).toBe(true)
  })

  it.each(['localStorage', 'sessionStorage'] as const)(
    'reads null, keeps no write, and warns when %s is turned off',
    (global) => {
      const warn = vi.spyOn(console, 'warn').mockImplementation(() => {})
      const area = global === 'localStorage' ? 'local' : 'session'
      vi.stubGlobal(global, null)
      try {
        expect(readStored(KEY, area)).toBeNull()
        expect(writeStored(KEY, 'a', area)).toBe(false)
        expect(writeStored(KEY, null, area)).toBe(false)
      } finally {
        // Before the file's own cleanup, which clears local storage.
        vi.unstubAllGlobals()
      }
      expect(warn).toHaveBeenCalledOnce()
    },
  )

  it('lets an error that is not a storage failure reach the caller', () => {
    vi.spyOn(Storage.prototype, 'getItem').mockImplementation(() => {
      throw new TypeError('not storage')
    })
    expect(() => readStored(KEY)).toThrow(TypeError)
  })
})

describe('createStoredValue', () => {
  it('starts from the stored value, parsed', () => {
    localStorage.setItem(KEY, '7')
    expect(numberStore().get()).toBe(7)
  })

  it('persists a set value and tells subscribers', () => {
    const store = numberStore()
    const listener = vi.fn()
    onTestFinished(store.subscribe(listener))

    store.set(3)

    expect(store.get()).toBe(3)
    expect(localStorage.getItem(KEY)).toBe('3')
    expect(listener).toHaveBeenCalledTimes(1)
  })

  it('reads storage once, so memory wins afterwards', () => {
    const store = numberStore()
    expect(store.get()).toBe(0)
    localStorage.setItem(KEY, '9')
    expect(store.get()).toBe(0)
  })

  it('keeps a value set while storage is blocked', () => {
    blockStorage()
    const store = numberStore()
    store.set(5)
    expect(store.get()).toBe(5)
  })

  it('stops telling a subscriber once it unsubscribes', () => {
    const store = numberStore()
    const listener = vi.fn()
    store.subscribe(listener)()
    store.set(1)
    expect(listener).not.toHaveBeenCalled()
  })

  it('re-reads storage and tells subscribers on reload', () => {
    const store = numberStore()
    const listener = vi.fn()
    onTestFinished(store.subscribe(listener))
    store.get()
    localStorage.setItem(KEY, '4')

    store.reload()

    expect(store.get()).toBe(4)
    expect(listener).toHaveBeenCalledTimes(1)
  })
})

describe('onOtherTabWrite', () => {
  it('runs for a write to one of its keys, or a clear', () => {
    const onWrite = vi.fn()
    onTestFinished(onOtherTabWrite([KEY], onWrite))

    otherTabWrote(KEY)
    otherTabWrote(null)

    expect(onWrite).toHaveBeenCalledTimes(2)
  })

  it('ignores writes to other keys', () => {
    const onWrite = vi.fn()
    onTestFinished(onOtherTabWrite([KEY], onWrite))

    otherTabWrote('crosstune.test.other')

    expect(onWrite).not.toHaveBeenCalled()
  })

  it('stops once torn down', () => {
    const onWrite = vi.fn()
    onOtherTabWrite([KEY], onWrite)()

    otherTabWrote(KEY)

    expect(onWrite).not.toHaveBeenCalled()
  })
})

describe('createStoredFlag', () => {
  it('tells a subscriber of a change another tab made to one of its keys', () => {
    const flag = createStoredFlag('crosstune.test.flag.')
    const listener = vi.fn()
    onTestFinished(flag.subscribe(listener))

    otherTabWrote('crosstune.test.flag.user_1')
    otherTabWrote('crosstune.test.other')

    expect(listener).toHaveBeenCalledTimes(1)
  })

  it('warns without the user ID when storage is blocked', () => {
    blockStorage()
    const warn = vi.spyOn(console, 'warn').mockImplementation(() => {})
    const flag = createStoredFlag('crosstune.test.flag.')

    expect(flag.isSet('user_1')).toBe(false)
    expect(flag.set('user_1')).toBe(false)

    expect(warn).toHaveBeenCalled()
    expect(warn.mock.calls.map(([message]) => String(message)).join()).not.toContain('user_1')
  })
})

describe('askToKeepStorage', () => {
  function stubPersist(answer: boolean) {
    const persist = vi.fn(async () => answer)
    Object.defineProperty(navigator, 'storage', { configurable: true, value: { persist } })
    onTestFinished(() => void Reflect.deleteProperty(navigator, 'storage'))
    return persist
  }

  const FIREFOX =
    'Mozilla/5.0 (Macintosh; Intel Mac OS X 10.15; rv:133.0) Gecko/20100101 Firefox/133.0'

  /** Makes the page report `userAgent`, as a given browser does. */
  function runIn(userAgent: string) {
    Object.defineProperty(navigator, 'userAgent', { configurable: true, value: userAgent })
    onTestFinished(() => void Reflect.deleteProperty(navigator, 'userAgent'))
  }

  /** The module as a fresh page load finds it. */
  async function loadPage() {
    vi.resetModules()
    return (await import('./storage')).askToKeepStorage
  }

  // Firefox shows the person a prompt, so its refusal is theirs and stands. Other browsers decide
  // without a prompt and may say yes later, as the site gains engagement.
  it.each([
    { browser: 'Firefox', userAgent: FIREFOX, asks: 1 },
    {
      browser: 'Chrome',
      userAgent:
        'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
      asks: 2,
    },
    {
      browser: 'Safari',
      userAgent:
        'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.1 Safari/605.1.15',
      asks: 2,
    },
    {
      browser: 'Firefox on iOS',
      userAgent:
        'Mozilla/5.0 (iPhone; CPU iPhone OS 18_1 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) FxiOS/133.0 Mobile/15E148 Safari/605.1.15',
      asks: 2,
    },
  ])(
    'after a refusal in $browser, asks $asks times over two page loads of two saves',
    async ({ userAgent, asks }) => {
      const persist = stubPersist(false)
      runIn(userAgent)
      for (let pageLoad = 0; pageLoad < 2; pageLoad++) {
        const ask = await loadPage()
        expect(await ask()).toBe(false)
        expect(await ask()).toBe(false)
      }
      expect(persist).toHaveBeenCalledTimes(asks)
    },
  )

  /** Makes the page run as an installed app, or as a browser tab for false. */
  function runStandalone(standalone: boolean) {
    Object.defineProperty(navigator, 'standalone', { configurable: true, value: standalone })
    onTestFinished(() => void Reflect.deleteProperty(navigator, 'standalone'))
  }

  it.each([
    { declinedIn: 'a browser tab', askedIn: 'the installed app', first: false, then: true },
    { declinedIn: 'the installed app', askedIn: 'a browser tab', first: true, then: false },
  ])('asks once more in $askedIn after a refusal in $declinedIn', async ({ first, then }) => {
    const persist = stubPersist(false)
    runIn(FIREFOX)
    runStandalone(first)
    await askToKeepStorage()
    await askToKeepStorage()
    runStandalone(then)
    await askToKeepStorage()
    await askToKeepStorage()
    expect(persist).toHaveBeenCalledTimes(2)
  })

  it('asks on every save while the browser has not refused', async () => {
    const persist = stubPersist(true)
    expect(await askToKeepStorage()).toBe(true)
    await askToKeepStorage()
    expect(persist).toHaveBeenCalledTimes(2)
  })
})
