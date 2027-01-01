import type { ReactElement } from 'react'
import { expect } from 'vitest'
import { page } from 'vitest/browser'
import type { CrosstuneDb } from '../db/schema'
import type { LocalRecording } from '../db/types'
import {
  HIDE_NOW_PLAYING,
  NOW_PLAYING,
  OPEN_RECORDING_PAGE,
} from '../features/player/fullPlayerCopy'
import { PLAYER_REGION } from '../features/player/playerCopy'
import { OPEN_RECORDING } from '../features/player/transportCopy'
import { playName } from '../features/recordings/recordingNames'
import { openTestDb } from './db'
import { fakePlaybackEngine } from './providers'
import { recordingFile, recordingRow, tuneRow, userTuneRow } from './rows'
import { destination } from '../layout/destinations'
import { RECORDING } from '../text/format'
import type { Density } from '../platform/density'
import { renderApp } from './renderApp'
import { WAVEFORM_LABEL } from '../features/practice/practiceCopy'
import { LOOPS_LABEL } from '../ui/player/playerToolCopy'

const RECORDINGS = destination('recordings')

export const PHONE = { width: 390, height: 844 }
export const WIDE = { width: 1280, height: 800 }
export const RECORDING_LABEL = 'Fast recording'

export interface PracticeSeed {
  /** The server has the recording too. */
  ready?: boolean
  /** Filed under the tune, or under none. */
  filed?: boolean
  /** More of the recording's row, such as its speed. */
  recording?: Partial<LocalRecording>
  playbackEngine?: ReturnType<typeof fakePlaybackEngine>
  density?: Density
  /** Wraps the app, such as with an element a test needs beside it. */
  wrap?: (app: ReactElement) => ReactElement
}

/** A tune with a recording this device holds, a minute long unless `recording` says otherwise. */
async function seed(
  db: CrosstuneDb,
  { ready = false, filed = true, recording = {} }: PracticeSeed,
) {
  await db.tunes.put(tuneRow('t1', 'Old Joe Clark'))
  await db.user_tunes.put(userTuneRow('u-t1', 't1'))
  const row: Partial<LocalRecording> = {
    tune_id: filed ? 't1' : null,
    label: RECORDING_LABEL,
    duration_ms: 60_000,
    source_duration_ms: 60_000,
    ...recording,
  }
  await db.recordings.put(recordingRow('r1', ready ? { ...row, state: 'ready' } : row))
  await db.recording_files.put(
    recordingFile('r1', {
      blob: new Blob(['x'], { type: 'audio/mp4' }),
      // The file holds the whole source, so a longer recording's length reaches the engine.
      local_duration_ms: row.source_duration_ms ?? 60_000,
    }),
  )
}

/** The app at `frame`, playing the seeded recording from its row. */
export async function mountPlaying(
  frame: { width: number; height: number },
  options: PracticeSeed = {},
) {
  const db = openTestDb()
  await seed(db, options)
  const engine = options.playbackEngine ?? fakePlaybackEngine()
  const { router } = await renderApp({
    path: RECORDINGS.root,
    db,
    frame,
    playbackEngine: engine,
    density: options.density,
    wrap: options.wrap,
  })
  await page
    .getByRole('row', { name: new RegExp(RECORDING_LABEL) })
    .first()
    .getByRole('button', { name: playName(RECORDING_LABEL), exact: true })
    .click()
  await expect.element(player()).toBeVisible()
  return { db, engine, router }
}

export const player = () => page.getByRole('region', { name: PLAYER_REGION })
/** The recording page, as the detail's landmark names it. */
export const recordingPage = () => page.getByRole('main', { name: RECORDING })
export const practice = () => document.querySelector<HTMLElement>('[data-practice]')
/** The player area of the recording page, for a wait on it. */
export const practiceArea = () => page.getByCss('[data-practice]')
/** Waits until nothing in the player area matches `selector`, with the area itself still shown. */
export async function expectGoneFromPractice(selector: string) {
  await expect.element(practiceArea().getByCss(selector)).not.toBeInTheDocument()
  expect(practice()).not.toBeNull()
}
/** The waveform that seeks, in the player area. */
export const scrubber = () =>
  practiceArea().getByCss(`[role="slider"][aria-label="${WAVEFORM_LABEL}"]`)
export const waveform = () => practice()?.querySelector<HTMLElement>('[data-practice-waveform]')

/** A key pressed with focus on nothing in particular, cancelable as a real press is. */
export function press(key: string, init: KeyboardEventInit = {}) {
  const event = new KeyboardEvent('keydown', { key, bubbles: true, cancelable: true, ...init })
  document.body.dispatchEvent(event)
  return event
}

export const nowPlayingPanel = () => page.getByRole('complementary', { name: NOW_PLAYING })

/**
 * Opens the page of the recording the bar plays, `title`: from the Now Playing panel on wide,
 * and on the phone and split from the full player the bar opens, or straight from the bar for
 * playback a page started.
 */
export async function openFromBar(title: string = RECORDING_LABEL) {
  const panelButton = player().getByRole('button', { name: NOW_PLAYING, exact: true })
  const barItem = player().getByRole('button', { name: OPEN_RECORDING(title) })
  await expect.element(panelButton.or(barItem).first()).toBeInTheDocument()
  // On wide the bar's title opens the panel, so it is named for the panel, not the page.
  if (!barItem.query()) {
    if (!nowPlayingPanel().query()) await panelButton.click()
    await nowPlayingPanel().getByRole('button', { name: OPEN_RECORDING_PAGE, exact: true }).click()
    await expect
      .element(recordingPage().getByRole('heading', { level: 1 }))
      .toHaveTextContent(title)
    // Closed again, so the page has the width it has with no panel.
    await nowPlayingPanel().getByRole('button', { name: HIDE_NOW_PLAYING, exact: true }).click()
    await expect.element(nowPlayingPanel()).not.toBeInTheDocument()
    return
  }
  await barItem.click()
  const openFromFullPlayer = page
    .getByRole('dialog')
    .getByRole('button', { name: OPEN_RECORDING_PAGE, exact: true })
  const openedHeading = recordingPage()
    .getByRole('heading', { level: 1 })
    .filter({ hasText: title })
  await expect.element(openedHeading.or(openFromFullPlayer).first()).toBeInTheDocument()
  if (!openedHeading.query()) {
    await openFromFullPlayer.click()
    // Shortcuts and the page's layout wait for the sheet to finish leaving.
    await expect.element(page.getByRole('dialog')).not.toBeInTheDocument()
  }
}

/** Opens the recording's page on Listen from the bar, once its scrubber knows the length. */
export async function openPractice() {
  await openFromBar()
  await expect.element(scrubber()).toHaveAttribute('aria-valuemax', expect.stringMatching(/[1-9]/))
}

/** Opens loop editing from the Loops tool, once its zoomed waveform has a scale. */
export async function openLoopEditing() {
  await recordingPage()
    .getByRole('button', { name: new RegExp(`^${LOOPS_LABEL}`) })
    .click()
  await expect
    .element(practiceArea().getByCss('[data-practice-waveform]'))
    .toHaveAttribute('data-px-per-s', expect.stringMatching(/./))
}
