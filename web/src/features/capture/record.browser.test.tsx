import { page, userEvent } from 'vitest/browser'
import type { ReactElement } from 'react'
import { expect, it, onTestFinished, vi } from 'vitest'
import { AnalyticsProvider } from '../../usage/AnalyticsProvider'
import { recordingAnalytics } from '../../usage/testing'
import { RECORD_LABEL, RECORD_TEXT, TAB_BAR } from '../../layout/tabs'
import { createTune } from '../../commands/tunes'
import type { CrosstuneDb } from '../../db/schema'
import {
  DISCARD_TITLE,
  FILING_UNDER,
  LOCATION_NOTE_BODY,
  LOCATION_NOTE_TITLE,
  NEW_RECORDING,
  STOP,
} from './recordCopy'
import { lastPlaceFilled, recordingPlace } from '../plan/planCopy'
import { PARTIAL_SAVE } from './recordingSession'
import { RECORDINGS_SECTION } from '../tune/tuneScreenCopy'
import { RECORD } from '../tune/tuneMediaCopy'
import { emulateReducedMotion } from '../../test/reducedMotion'
import { openTestDb } from '../../test/db'
import { FakeRecorder, fakeMediaForTest } from '../../test/fakeMedia'
import {
  fakeLocationPermissionForTest,
  type FakeLocationPermission,
} from '../../test/fakeLocationPermission'
import { CANCEL, CONTINUE, OK } from '../../ui/confirmCopy'
import { dragDown } from '../../test/gestures'

import { seen } from '../../test/events'
import { pressBackdrop } from '../../test/pressPage'
import { renderApp } from '../../test/renderApp'
import { entitlementRow, oldestRecordings } from '../../test/rows'
import { TUNE } from '../tune/tunePageCopy'

const PHONE = { width: 390, height: 844 }
const WIDE = { width: 1280, height: 800 }

const sheet = () => page.getByRole('dialog', { name: NEW_RECORDING })
const recordControl = () => document.querySelector('[data-testid="record-control"]')
const recorderState = () => FakeRecorder.instances[0]?.state
const path = (router: { state: { location: { pathname: string } } }) => () =>
  router.state.location.pathname

async function seedTune(db: CrosstuneDb, title = "Soldier's Joy") {
  const { tuneId } = await createTune(
    db,
    { composer_names: [], title },
    { learned_from_names: [], status: 'known' },
  )
  return tuneId
}

/** Opens the recorder from the tune page's start card, which files under that tune. */
async function recordFromTunePage() {
  await page
    .getByRole('main', { name: TUNE })
    .getByRole('button', { name: RECORD, exact: true })
    .click()
}

/**
 * A geolocation whose first request waits for `answer`, which also settles the permission as a
 * browser prompt would. Every later request fails at once, so none outlives the test. Call it
 * after `fakeMediaForTest`, which puts the real one back.
 */
function promptedGeolocation(permission: FakeLocationPermission) {
  let held: { ok: PositionCallback; fail?: PositionErrorCallback | null } | null = null
  let asked = 0
  Object.defineProperty(navigator, 'geolocation', {
    configurable: true,
    value: {
      getCurrentPosition: (ok: PositionCallback, fail?: PositionErrorCallback | null) => {
        asked += 1
        if (asked === 1) held = { ok, fail }
        else fail?.({ code: 1 } as GeolocationPositionError)
      },
    },
  })
  return {
    asked: () => asked,
    answer: (state: 'granted' | 'denied' | 'dismissed') => {
      if (state !== 'dismissed') permission.set(state)
      if (state === 'granted') {
        held?.ok({
          coords: { latitude: 36.66, longitude: -80.92, accuracy: 12 },
        } as GeolocationPosition)
      } else {
        held?.fail?.({ code: 1 } as GeolocationPositionError)
      }
    },
  }
}

const locationNote = () => sheet().getByRole('heading', { name: LOCATION_NOTE_TITLE })

it.each(['granted', 'denied'] as const)(
  'asks for location before the first recording, and starts it once the answer is %s',
  async (state) => {
    const { getUserMedia } = fakeMediaForTest()
    const permission = fakeLocationPermissionForTest('prompt')
    const geolocation = promptedGeolocation(permission)
    await renderApp({ path: '/catalog', db: openTestDb(), frame: PHONE, density: 'touch' })
    await page.getByRole('button', { name: RECORD_LABEL }).click()

    await expect.element(locationNote()).toBeVisible()
    await expect.element(sheet().getByText(LOCATION_NOTE_BODY)).toBeVisible()
    expect(getUserMedia).not.toHaveBeenCalled()
    await sheet().getByRole('button', { name: CONTINUE }).click()
    await expect.poll(geolocation.asked).toBe(1)
    expect(getUserMedia).not.toHaveBeenCalled()

    geolocation.answer(state)

    await expect.element(sheet().getByRole('timer')).toBeVisible()
    await expect.element(locationNote()).not.toBeInTheDocument()
    expect(getUserMedia).toHaveBeenCalledTimes(1)
  },
)

it('shows the location note only once, even when the prompt was dismissed', async () => {
  fakeMediaForTest()
  const permission = fakeLocationPermissionForTest('prompt')
  const geolocation = promptedGeolocation(permission)
  await renderApp({ path: '/catalog', db: openTestDb(), frame: PHONE, density: 'touch' })
  await page.getByRole('button', { name: RECORD_LABEL }).click()
  await sheet().getByRole('button', { name: CONTINUE }).click()
  await expect.poll(geolocation.asked).toBe(1)
  geolocation.answer('dismissed')
  await expect.element(sheet().getByRole('timer')).toBeVisible()
  // The recording reads Continue's answer, so a dismissed prompt is never raised a second time.
  expect(geolocation.asked()).toBe(1)
  await sheet().getByRole('button', { name: STOP }).click()
  await expect.element(sheet()).not.toBeInTheDocument()

  await page.getByRole('button', { name: RECORD_LABEL }).click()

  await expect.element(sheet().getByRole('timer')).toBeVisible()
  expect(locationNote().query()).toBeNull()
})

it('closes from the location note with Cancel and never starts a recording', async () => {
  const { getUserMedia } = fakeMediaForTest()
  fakeLocationPermissionForTest('prompt')
  const db = openTestDb()
  await renderApp({ path: '/catalog', db, frame: PHONE, density: 'touch' })
  await page.getByRole('button', { name: RECORD_LABEL }).click()
  await expect.element(locationNote()).toBeVisible()
  await sheet().getByRole('button', { name: CANCEL }).click()
  await expect.element(sheet()).not.toBeInTheDocument()
  expect(getUserMedia).not.toHaveBeenCalled()
  expect(await db.recording_files.count()).toBe(0)
})

it('starts the recording with no location note once location is allowed', async () => {
  fakeMediaForTest()
  fakeLocationPermissionForTest('granted')
  await renderApp({ path: '/catalog', db: openTestDb(), frame: PHONE, density: 'touch' })
  await page.getByRole('button', { name: RECORD_LABEL }).click()
  await expect.element(sheet().getByRole('timer')).toBeVisible()
  expect(locationNote().query()).toBeNull()
})

it('records from the round Record button at 390, with the timer up and the button out of reach', async () => {
  fakeMediaForTest()
  await renderApp({ path: '/catalog', db: openTestDb(), frame: PHONE, density: 'touch' })
  await page.getByRole('button', { name: RECORD_LABEL }).click()

  await expect.element(sheet()).toBeVisible()
  await expect.element(sheet().getByRole('timer')).toBeVisible()
  await expect.element(sheet().getByRole('button', { name: STOP })).toBeVisible()
  await expect.poll(() => recordControl()?.getAttribute('aria-hidden')).toBe('true')
  await expect.element(page.getByRole('button', { name: RECORD_LABEL })).not.toBeInTheDocument()
  // The tabs sit behind the sheet, so no tab switch can leave a live recording behind.
  const tabs = page.getByRole('navigation', { name: TAB_BAR, includeHidden: true })
  await expect.poll(() => tabs.element().closest('[inert]')).not.toBeNull()
})

it('stays open and recording through Escape, a backdrop press, a drag down, and back', async () => {
  fakeMediaForTest()
  const { router } = await renderApp({
    path: '/catalog',
    db: openTestDb(),
    frame: PHONE,
    density: 'touch',
  })
  await router.navigate('/recordings')
  await page.getByRole('button', { name: RECORD_LABEL }).click()
  await expect.element(sheet().getByRole('timer')).toBeVisible()

  await userEvent.keyboard('{Escape}')
  const clicks = seen('click')
  await pressBackdrop()
  await expect.poll(clicks).toBe(1)
  await dragDown(sheet(), 400)
  await router.navigate(-1)

  await expect.poll(path(router)).toBe('/recordings')
  await expect.element(sheet()).toBeVisible()
  await expect.element(page.getByRole('dialog', { name: DISCARD_TITLE })).not.toBeInTheDocument()
  expect(recorderState()).toBe('recording')
})

it('asks before Cancel discards a live recording, and keeps recording when declined', async () => {
  fakeMediaForTest()
  const db = openTestDb()
  await renderApp({ path: '/catalog', db, frame: PHONE, density: 'touch' })
  await page.getByRole('button', { name: RECORD_LABEL }).click()
  await expect.element(sheet().getByRole('timer')).toBeVisible()

  await sheet().getByRole('button', { name: CANCEL }).click()
  const question = page.getByRole('dialog', { name: DISCARD_TITLE })
  await expect.element(question).toBeVisible()
  await question.getByRole('button', { name: CANCEL }).click()

  await expect.element(question).not.toBeInTheDocument()
  await expect.element(sheet()).toBeVisible()
  expect(recorderState()).toBe('recording')
  expect(await db.recordings.count()).toBe(0)
})

it('files under the tune it started from and names it', async () => {
  fakeMediaForTest()
  const db = openTestDb()
  const tuneId = await seedTune(db)
  await renderApp({ path: `/catalog/${tuneId}`, db, frame: PHONE, density: 'touch' })
  await recordFromTunePage()

  await expect.element(sheet().getByText(`${FILING_UNDER} Soldier's Joy`)).toBeVisible()
})

it("saves on Stop and slides the new recording into the tune's recordings", async () => {
  fakeMediaForTest()
  const db = openTestDb()
  const tuneId = await seedTune(db)
  const { router } = await renderApp({
    path: `/catalog/${tuneId}`,
    db,
    frame: PHONE,
    density: 'touch',
  })
  await recordFromTunePage()
  await expect.element(sheet().getByRole('timer')).toBeVisible()

  await sheet().getByRole('button', { name: STOP }).click()

  await expect.element(sheet()).not.toBeInTheDocument()
  await expect.poll(() => db.recordings.count()).toBe(1)
  const [saved] = await db.recordings.toArray()
  expect(saved!.tune_id).toBe(tuneId)
  const recordings = page.getByRole('main', { name: TUNE }).getByRole('grid', {
    name: RECORDINGS_SECTION,
  })
  await expect.element(recordings.getByRole('row')).toBeVisible()
  await expect.element(recordings.getByRole('row')).toHaveAttribute('data-new')
  // Already on the tune's page, so nothing was pushed.
  expect(path(router)()).toBe(`/catalog/${tuneId}`)
})

it('says what a partly saved recording lost, then that it took the last free place', async () => {
  fakeMediaForTest()
  const db = openTestDb()
  await db.entitlements.put(entitlementRow())
  await db.recordings.bulkPut(oldestRecordings(4))
  await renderApp({ path: '/catalog', db, frame: PHONE, density: 'touch' })
  await page.getByRole('button', { name: RECORD_LABEL }).click()
  await expect.element(sheet().getByRole('timer')).toBeVisible()
  FakeRecorder.instances[0]!.emit('first')
  await expect.poll(() => db.recording_chunks.count()).toBe(1)
  vi.spyOn(db.recording_chunks, 'put').mockRejectedValueOnce(new Error('Disk full'))

  await sheet().getByRole('button', { name: STOP }).click()

  await expect.element(page.getByText(PARTIAL_SAVE)).toBeVisible()
  await expect.element(sheet()).not.toBeInTheDocument()
  const lastPlace = page.getByText(lastPlaceFilled(5))
  expect(lastPlace.query()).toBeNull()
  await page.getByRole('button', { name: OK, exact: true }).click()
  await expect.element(lastPlace).toBeVisible()
})

it('records from the sidebar capsule at 1280 and goes to Recordings once saved', async () => {
  fakeMediaForTest()
  const db = openTestDb()
  const { router } = await renderApp({ path: '/catalog', db, frame: WIDE, density: 'pointer' })
  const capsule = page.getByRole('button', { name: RECORD_LABEL })
  await expect.element(capsule).toHaveTextContent(RECORD_TEXT)
  await capsule.click()

  await expect.element(sheet().getByRole('timer')).toBeVisible()
  await expect.poll(() => recordControl()?.getAttribute('aria-hidden')).toBe('true')

  await sheet().getByRole('button', { name: STOP }).click()

  await expect.element(sheet()).not.toBeInTheDocument()
  await expect.poll(path(router)).toBe('/recordings')
  await expect.poll(() => document.querySelectorAll('[data-new]').length).toBe(1)
})

it.each([
  ['390x844', { width: 390, height: 844 }],
  ['375x667', { width: 375, height: 667 }],
])('keeps Stop on screen at %s with every line shown', async (_name, frame) => {
  fakeMediaForTest()
  const db = openTestDb()
  await db.entitlements.put(entitlementRow())
  const tuneId = await seedTune(db)
  await renderApp({ path: `/catalog/${tuneId}`, db, frame, density: 'touch' })
  await recordFromTunePage()
  await expect.element(sheet().getByText(`${FILING_UNDER} Soldier's Joy`)).toBeVisible()
  await expect.element(sheet().getByText(recordingPlace(1, 5))).toBeVisible()
  const stop = sheet().getByRole('button', { name: STOP })
  await expect.element(stop).toBeVisible()

  // The sheet settles from below, so Stop's box is read once it has stopped moving.
  let last = Number.NaN
  await expect
    .poll(() => {
      const bottom = stop.element().getBoundingClientRect().bottom
      const settled = bottom === last
      last = bottom
      return settled
    })
    .toBe(true)
  expect(last).toBeLessThanOrEqual(window.innerHeight)
})

/** Makes a recording from the tune page and stops it, returning the tune's Recordings grid. */
async function saveRecordingOnTunePage(db: CrosstuneDb) {
  const tuneId = await seedTune(db)
  await renderApp({ path: `/catalog/${tuneId}`, db, frame: PHONE, density: 'touch' })
  await recordFromTunePage()
  await expect.element(sheet().getByRole('timer')).toBeVisible()
  return {
    stop: () => sheet().getByRole('button', { name: STOP }).click(),
    recordings: () =>
      page.getByRole('main', { name: TUNE }).getByRole('grid', { name: RECORDINGS_SECTION }),
  }
}

it('marks the new recording from the moment its row first appears', async () => {
  fakeMediaForTest()
  const db = openTestDb()
  const { stop } = await saveRecordingOnTunePage(db)
  // Whether each row carried data-new as it entered the page.
  const entered: boolean[] = []
  const observer = new MutationObserver((mutations) => {
    for (const mutation of mutations)
      for (const node of mutation.addedNodes) {
        if (!(node instanceof Element)) continue
        const rows = node.matches('[role="row"]') ? [node] : node.querySelectorAll('[role="row"]')
        for (const row of rows) entered.push(row.hasAttribute('data-new'))
      }
  })
  observer.observe(document.body, { childList: true, subtree: true })
  onTestFinished(() => observer.disconnect())

  await stop()

  await expect.poll(() => entered.length).toBeGreaterThan(0)
  expect(entered.every(Boolean)).toBe(true)
})

it('keeps the tint and drops the slide under reduced motion', async () => {
  await emulateReducedMotion()
  fakeMediaForTest()
  const db = openTestDb()
  const { stop, recordings } = await saveRecordingOnTunePage(db)

  await stop()

  const row = recordings().getByRole('row')
  await expect.element(row).toHaveAttribute('data-new')
  const style = getComputedStyle(row.element())
  expect(style.animationName).toBe('none')
  const tint = getComputedStyle(row.element(), '::after')
  expect(Number.parseFloat(tint.animationDuration)).toBeGreaterThan(0)
  expect(Number.parseFloat(tint.animationDelay)).toBe(0)
})

function withAnalytics() {
  const analytics = recordingAnalytics()
  return {
    analytics,
    wrap: (app: ReactElement) => <AnalyticsProvider client={analytics}>{app}</AnalyticsProvider>,
  }
}

it('reports recording_started with any_screen as the source from the round Record button', async () => {
  fakeMediaForTest()
  const { analytics, wrap } = withAnalytics()
  await renderApp({ path: '/catalog', db: openTestDb(), frame: PHONE, density: 'touch', wrap })
  await page.getByRole('button', { name: RECORD_LABEL }).click()

  await expect
    .poll(() => analytics.sends())
    .toEqual([{ name: 'recording_started', props: { source: 'any_screen' } }])
})

it('reports recording_started with the tune as the source from a tune page', async () => {
  fakeMediaForTest()
  const db = openTestDb()
  const tuneId = await seedTune(db)
  const { analytics, wrap } = withAnalytics()
  await renderApp({ path: `/catalog/${tuneId}`, db, frame: PHONE, density: 'touch', wrap })
  await recordFromTunePage()

  await expect
    .poll(() => analytics.sends())
    .toEqual([{ name: 'recording_started', props: { source: 'tune' } }])
})
