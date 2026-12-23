import { act, render } from '@testing-library/react'
import { beforeEach, describe, expect, it, onTestFinished, vi } from 'vitest'
import { page } from 'vitest/browser'
import { ApiError } from '../api/client'
import { SPLASH_LABEL } from '../auth/links'
import type { CrosstuneDb } from '../db/schema'
import { TRY_AGAIN } from '../features/recordings/export/exportCopy'
import { SIGN_OUT } from '../features/settings/settingsCopy'
import { applyPullPage } from '../sync/apply'
import { createSyncEngine } from '../sync/engine'
import { openTestDb } from '../test/db'
import { createFakeApi, serverTune } from '../test/fakeApi'
import { dataProviders, fakeEngine } from '../test/providers'
import { emulateReducedMotion } from '../test/reducedMotion'
import { tuneRow } from '../test/rows'
import { clickStill, elementStill, pollStill } from '../test/stillPoll'
import { FIRST_DOWNLOAD_WAIT, SPLASH_MINIMUM_MS } from '../theme/motion'
import { noopAnalytics } from '../usage/client'
import { LOAD_FAILED_TITLE, LOADING_TUNES } from './firstDownloadCopy'
import { FirstDownloadGate } from './FirstDownloadGate'

vi.mock('@clerk/react', () => ({
  useAuth: () => ({ signOut: async () => {} }),
  useUser: () => ({ user: null }),
}))

const APP = 'The app'

const app = () => page.getByText(APP)
const splash = () => page.getByRole('status', { name: SPLASH_LABEL })
const loadFailed = () => page.getByRole('heading', { name: LOAD_FAILED_TITLE })
const button = (name: string) => page.getByRole('button', { name })

let db: CrosstuneDb

beforeEach(() => {
  db = openTestDb()
})

function renderGate(engine = fakeEngine()) {
  render(
    <FirstDownloadGate>
      <p>{APP}</p>
    </FirstDownloadGate>,
    { wrapper: dataProviders({ db, engine }) },
  )
}

const pullPage = (id: string, seq: number, hasMore: boolean) =>
  act(() =>
    applyPullPage(db, [{ table: 'tunes', row: serverTune({ id, server_seq: seq }) }], seq, hasMore),
  )

function setOnline(online: boolean) {
  vi.spyOn(navigator, 'onLine', 'get').mockReturnValue(online)
  window.dispatchEvent(new Event(online ? 'online' : 'offline'))
}

function fakeTimers() {
  vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout', 'performance'] })
  onTestFinished(() => {
    vi.restoreAllMocks()
    vi.useRealTimers()
  })
}

/** The splash shows before the database is read, so its timers can start after it appears. */
const waitStarted = () => pollStill(() => vi.getTimerCount()).toBeGreaterThanOrEqual(2)

const advance = (ms: number) => act(async () => vi.advanceTimersByTime(ms))

describe('FirstDownloadGate', () => {
  it('keeps the app hidden until the last page is stored', async () => {
    renderGate()
    await expect.element(splash()).toBeInTheDocument()
    await pullPage('first', 1, true)
    await expect.element(splash()).toBeInTheDocument()
    await expect.element(app()).not.toBeInTheDocument()
    await pullPage('last', 2, false)
    await expect.element(app()).toBeInTheDocument()
    await expect.element(splash()).not.toBeInTheDocument()
  })

  it('keeps a quick loading screen up long enough to see', async () => {
    fakeTimers()
    await db.tunes.put(tuneRow('kept', 'Kept'))
    renderGate()
    await waitStarted()
    await advance(SPLASH_MINIMUM_MS - 1)
    await elementStill(splash()).toBeInTheDocument()
    await elementStill(app()).not.toBeInTheDocument()
    await advance(1)
    await elementStill(app()).toBeInTheDocument()
  })

  it('opens on a device that holds tunes, with no connection', async () => {
    onTestFinished(() => void vi.restoreAllMocks())
    setOnline(false)
    await db.tunes.put(tuneRow('kept', 'Kept'))
    renderGate()
    await expect.element(app()).toBeInTheDocument()
    await expect.element(loadFailed()).not.toBeInTheDocument()
  })

  it('waits through a refused token, then opens', async () => {
    fakeTimers()
    const fake = createFakeApi()
    fake.fail(new ApiError(401, null))
    const engine = createSyncEngine({
      analytics: noopAnalytics,
      db,
      api: fake.api,
      isOnline: () => true,
    })
    onTestFinished(() => engine.stop())
    renderGate(engine)
    await act(() => engine.sync())
    expect(engine.status()).toBe('unauthorized')
    await elementStill(splash()).toBeInTheDocument()
    await elementStill(app()).not.toBeInTheDocument()
    fake.fail(null)
    await advance(1000)
    await elementStill(app()).toBeInTheDocument()
  })

  it('says what is loading, then that it could not load, and tries again', async () => {
    fakeTimers()
    const sync = vi.fn(async () => {})
    renderGate(fakeEngine({ sync }))
    await waitStarted()
    await elementStill(splash()).toBeInTheDocument()
    await elementStill(page.getByText(LOADING_TUNES)).not.toBeInTheDocument()
    await advance(FIRST_DOWNLOAD_WAIT.slowMs)
    await elementStill(page.getByText(LOADING_TUNES)).toBeInTheDocument()
    await advance(FIRST_DOWNLOAD_WAIT.failedMs - FIRST_DOWNLOAD_WAIT.slowMs)
    await elementStill(loadFailed()).toBeInTheDocument()
    await elementStill(button(SIGN_OUT)).toBeEnabled()
    await act(async () => clickStill(button(TRY_AGAIN)))
    expect(sync).toHaveBeenCalledOnce()
    await elementStill(loadFailed()).not.toBeInTheDocument()
    await elementStill(splash()).toBeInTheDocument()
  })

  it('keeps waiting while pages still land', async () => {
    fakeTimers()
    renderGate()
    await waitStarted()
    await advance(FIRST_DOWNLOAD_WAIT.failedMs - 1000)
    await pullPage('first', 1, true)
    await advance(1000)
    await elementStill(splash()).toBeInTheDocument()
    await elementStill(loadFailed()).not.toBeInTheDocument()
  })

  it('opens from the message once a later try succeeds', async () => {
    fakeTimers()
    renderGate()
    await waitStarted()
    await advance(FIRST_DOWNLOAD_WAIT.failedMs)
    await elementStill(loadFailed()).toBeInTheDocument()
    await pullPage('late', 1, false)
    await elementStill(app()).toBeInTheDocument()
  })

  it('says at once that nothing can load without a connection, and waits again with one', async () => {
    onTestFinished(() => void vi.restoreAllMocks())
    setOnline(false)
    renderGate()
    await expect.element(loadFailed()).toBeInTheDocument()
    await act(async () => setOnline(true))
    await expect.element(splash()).toBeInTheDocument()
    await expect.element(loadFailed()).not.toBeInTheDocument()
  })

  it('draws no motion under reduced motion', async () => {
    await emulateReducedMotion()
    renderGate()
    await expect.element(splash()).toBeInTheDocument()
    const changes: MutationRecord[] = []
    const observer = new MutationObserver((records) => changes.push(...records))
    observer.observe(document.querySelector('main')!, { subtree: true, attributes: true })
    for (let frames = 0; frames < 5; frames++) await new Promise(requestAnimationFrame)
    changes.push(...observer.takeRecords())
    observer.disconnect()
    expect(changes).toEqual([])
  })
})
