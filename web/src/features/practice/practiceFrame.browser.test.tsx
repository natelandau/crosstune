import { expect, it, onTestFinished, vi } from 'vitest'
import { page, userEvent } from 'vitest/browser'
import type { CrosstuneDb } from '../../db/schema'
import type { LocalList, LocalListItem } from '../../db/types'
import { NEXT_TUNE } from '../player/playerCopy'
import {
  OPEN_RECORDING,
  PLAY,
  REPEAT_LOOP,
  REPEATING,
  STOP_REPEATING_MARK,
} from '../player/transportCopy'
import { openTestDb } from '../../test/db'
import { FakeAudioElement, fakePlaybackEngine } from '../../test/providers'
import { loopRow, recordingFile, recordingRow, tuneRow, userTuneRow } from '../../test/rows'
import {
  mountPlaying,
  openLoopEditing,
  openPractice,
  PHONE,
  practice,
  recordingPage,
  WIDE,
} from '../../test/practice'
import { renderApp } from '../../test/renderApp'
import { SIDEBAR } from '../../app/Sidebar'

import { DONE } from '../../ui/confirmCopy'
import {
  DELETE_LOOP,
  LOOP_NAME_SUGGESTIONS,
  NEW_LOOP,
  NEXT_LOOP,
  WAVEFORM_LABEL,
} from './practiceCopy'
import { TAB_BAR } from '../../layout/tabs'
import { ISOLATE_LABEL, PITCH_LABEL, SPEED_LABEL } from '../../ui/player/playerToolCopy'
import { LISTEN } from '../recording/recordingPageCopy'

const dialog = () => recordingPage()
const box = (selector: string) =>
  practice()?.querySelector<HTMLElement>(selector)?.getBoundingClientRect() ?? null

it('shows the clock centered on a phone, with zoom under the waveform', async () => {
  await mountPlaying(PHONE)
  await openPractice()
  await openLoopEditing()
  await expect.poll(() => box('[data-practice-clock]')?.width ?? 0).toBeGreaterThan(0)
  const clock = practice()!.querySelector<HTMLElement>('[data-practice-clock]')!
  // How far the clock's words sit from practice's center.
  const offCenter = () => {
    const area = practice()!.getBoundingClientRect()
    const text = document.createRange()
    text.selectNodeContents(clock)
    const words = text.getBoundingClientRect()
    return Math.abs(words.left + words.width / 2 - (area.left + area.width / 2))
  }
  await expect.poll(offCenter).toBeLessThan(2)
  const placed = () => {
    const zoom = box('[data-zoom-control]')!
    const slot = box('[data-waveform-slot]')!
    // Under the waveform, so it never covers a loop's handle, and above the clock.
    return zoom.top >= slot.bottom - 0.5 && clock.getBoundingClientRect().top >= zoom.bottom - 0.5
  }
  await expect.poll(placed).toBe(true)
})

it('centers the transport in practice on a wide window', async () => {
  await mountPlaying(WIDE)
  await openPractice()
  await expect.poll(() => box('[data-player-transport]')?.width ?? 0).toBeGreaterThan(0)
  const transport = box('[data-player-transport]')!
  const area = practice()!.getBoundingClientRect()
  expect(
    Math.abs(transport.left + transport.width / 2 - (area.left + area.width / 2)),
  ).toBeLessThan(2)
})

it.each([
  ['768x1024', 'regular', { width: 768, height: 1024 }],
  ['810x1080', 'regular', { width: 810, height: 1080 }],
  ['820x1180', 'regular', { width: 820, height: 1180 }],
  ['768x1024', 'large', { width: 768, height: 1024 }],
  ['810x1080', 'large', { width: 810, height: 1080 }],
  ['820x1180', 'large', { width: 820, height: 1180 }],
] as const)(
  'shows every control on a %s touch tablet at the %s text size, unscrolled',
  async (_name, textSize, frame) => {
    if (textSize === 'large') {
      document.documentElement.dataset.textSize = 'large'
      onTestFinished(() => {
        delete document.documentElement.dataset.textSize
      })
    }
    const { db } = await mountPlaying(frame, { density: 'touch' })
    await db.tunes.update('t1', { part_structure: 'AABB' })
    await openPractice()
    await openLoopEditing()
    await dialog().getByRole('button', { name: NEW_LOOP, exact: true }).click()
    await expect.poll(() => practice()?.querySelector('button[data-name-tab]')).not.toBeNull()
    practice()!.querySelector<HTMLElement>('button[data-name-tab]')!.click()
    const chips = dialog().getByRole('group', { name: LOOP_NAME_SUGGESTIONS })
    await expect.element(chips.getByRole('button', { name: 'A part' })).toBeVisible()

    const scroller = practice()!.closest<HTMLElement>('[data-pane-scroller]')!
    expect(scroller.scrollHeight).toBeLessThanOrEqual(scroller.clientHeight)
    const shown = scroller.getBoundingClientRect()
    const controls = ['[data-player-transport]', '[data-player-tools]', '[data-zoom-control]'].map(
      (selector) => practice()!.querySelector<HTMLElement>(selector)!,
    )
    // New Loop became Delete Loop on the loop it made.
    for (const name of [DELETE_LOOP, NEXT_LOOP, DONE]) {
      controls.push(dialog().getByRole('button', { name, exact: true }).element() as HTMLElement)
    }
    controls.push(chips.getByRole('button', { name: 'A part' }).element() as HTMLElement)
    for (const control of controls) {
      const rect = control.getBoundingClientRect()
      expect(rect.top).toBeGreaterThanOrEqual(0)
      expect(rect.bottom).toBeLessThanOrEqual(Math.min(shown.bottom, frame.height) + 0.5)
    }
  },
)

it('scrolls the whole page, waveform included, on a phone too short for practice', async () => {
  await mountPlaying({ width: 390, height: 560 })
  await openPractice()
  await openLoopEditing()
  const scroller = practice()!.closest<HTMLElement>('[data-pane-scroller]')!
  await expect.poll(() => scroller.scrollHeight).toBeGreaterThan(scroller.clientHeight)
})

it('holds the screen awake while practice shows', async () => {
  const release = vi.fn(async () => {})
  const request = vi.fn(async () => {
    const sentinel = new EventTarget() as WakeLockSentinel
    Object.assign(sentinel, { released: false, type: 'screen', release })
    return sentinel
  })
  vi.spyOn(navigator, 'wakeLock', 'get').mockReturnValue({ request } as unknown as WakeLock)
  const { router } = await mountPlaying(WIDE)
  await openPractice()
  await expect.poll(() => request.mock.calls.length).toBe(1)
  await router.navigate(-1)
  await expect.poll(practice).toBeNull()
  await expect.poll(() => release.mock.calls.length).toBe(1)
  expect(request).toHaveBeenCalledTimes(1)
})

const shellNav = (name: string) => document.querySelector(`nav[aria-label="${name}"]`)
const scrubber = () => practice()?.querySelector(`[role="slider"][aria-label="${WAVEFORM_LABEL}"]`)

it('keeps playing in place across a frame change, with practice showing', async () => {
  const { engine } = await mountPlaying(WIDE)
  await openPractice()
  await expect.poll(() => engine.getState().playing).toBe(true)
  engine.seek(20_000)
  await expect.poll(() => engine.getState().positionMs).toBe(20_000)

  await page.viewport(PHONE.width, PHONE.height)
  await expect.poll(() => shellNav(TAB_BAR)).not.toBeNull()
  // The page folds to its tabs, where Listen, the tab it opened on, shows.
  await expect.poll(scrubber).not.toBeNull()
  expect(engine.getState().playing).toBe(true)
  expect(engine.getState().positionMs).toBe(20_000)

  await page.viewport(WIDE.width, WIDE.height)
  await expect.poll(() => shellNav(SIDEBAR)).not.toBeNull()
  await expect.poll(scrubber).not.toBeNull()
  expect(engine.getState().playing).toBe(true)
  expect(engine.getState().positionMs).toBe(20_000)
})

const TITLES = { t1: 'Old Joe Clark', t2: 'Forked Deer', t3: "Soldier's Joy" } as const
const AT = '2026-01-01T00:00:00.000Z'

type TuneId = keyof typeof TITLES

/** Thursday jam: each tune with a recording this device holds. */
async function seedList(db: CrosstuneDb, tunes: TuneId[]) {
  const row = { created_at: AT, updated_at: AT, deleted_at: null, server_seq: 0 }
  for (const [position, id] of tunes.entries()) {
    await db.tunes.put(tuneRow(id, TITLES[id]))
    await db.user_tunes.put(userTuneRow(`u-${id}`, id))
    const item: LocalListItem = {
      id: `i-${id}`,
      ...row,
      list_id: 'l1',
      user_tune_id: `u-${id}`,
      position,
    }
    await db.list_items.put(item)
    await db.recordings.put(
      recordingRow(`r-${id}`, {
        tune_id: id,
        label: `${TITLES[id]} recording`,
        duration_ms: 3000,
        source_duration_ms: 3000,
      }),
    )
    await db.recording_files.put(
      recordingFile(`r-${id}`, {
        blob: new Blob(['x'], { type: 'audio/mp4' }),
        local_duration_ms: 3000,
      }),
    )
  }
  const list: LocalList = { id: 'l1', ...row, name: 'Thursday jam', position: 0 }
  await db.lists.put(list)
}

it('stays on its own recording when a playing list moves to the next tune', async () => {
  const db = openTestDb()
  await seedList(db, ['t1', 't2', 't3'])
  const engine = fakePlaybackEngine(new FakeAudioElement() as unknown as HTMLAudioElement)
  await renderApp({ path: '/lists/l1', db, frame: WIDE, playbackEngine: engine })
  const play = page.getByRole('button', { name: PLAY, exact: true })
  await expect.element(play).toBeEnabled()
  await play.click()
  await page.getByRole('button', { name: OPEN_RECORDING(`${TITLES.t1} recording`) }).click()
  const title = recordingPage().getByRole('heading', { level: 1 })
  await expect.element(title).toHaveTextContent(`${TITLES.t1} recording`)

  await page.getByRole('button', { name: NEXT_TUNE }).click()
  await expect
    .element(page.getByRole('button', { name: OPEN_RECORDING(`${TITLES.t2} recording`) }))
    .toBeVisible()
  await expect.element(title).toHaveTextContent(`${TITLES.t1} recording`)
})

it("shows the list's controls in practice only while a list plays the page's recording", async () => {
  const db = openTestDb()
  await seedList(db, ['t1', 't2', 't3'])
  const engine = fakePlaybackEngine(new FakeAudioElement() as unknown as HTMLAudioElement)
  await renderApp({ path: '/lists/l1', db, frame: PHONE, playbackEngine: engine })
  const play = page.getByRole('button', { name: PLAY, exact: true })
  await expect.element(play).toBeEnabled()
  await play.click()
  await page.getByRole('button', { name: OPEN_RECORDING(`${TITLES.t1} recording`) }).click()
  const practice = page.getByRole('tabpanel', { name: LISTEN })
  const next = practice.getByRole('button', { name: NEXT_TUNE, exact: true })
  await expect.element(next).toBeVisible()

  // The list moves on, so the page's own recording is no longer the one it steps.
  await next.click()
  await expect
    .element(page.getByRole('button', { name: OPEN_RECORDING(`${TITLES.t2} recording`) }))
    .toBeVisible()
  await expect.element(next).not.toBeInTheDocument()
})

it('a list playing keeps the loop marks and shows no Repeating line', async () => {
  const db = openTestDb()
  await seedList(db, ['t1', 't2', 't3'])
  await db.recording_loops.put(
    loopRow({ recording_id: 'r-t1', label: 'A part', start_ms: 1000, end_ms: 2000 }),
  )
  const engine = fakePlaybackEngine(new FakeAudioElement() as unknown as HTMLAudioElement)
  await renderApp({ path: '/lists/l1', db, frame: PHONE, playbackEngine: engine })
  const play = page.getByRole('button', { name: PLAY, exact: true })
  await expect.element(play).toBeEnabled()
  await play.click()
  await page.getByRole('button', { name: OPEN_RECORDING(`${TITLES.t1} recording`) }).click()
  const listen = page.getByRole('tabpanel', { name: LISTEN })
  await expect.element(listen.getByRole('slider', { name: WAVEFORM_LABEL })).toBeVisible()
  await listen.getByRole('button', { name: REPEAT_LOOP('A part'), exact: true }).click()
  await expect.poll(() => engine.getState().loop?.id).toBe('loop-1')

  await expect
    .element(listen.getByRole('button', { name: STOP_REPEATING_MARK('A part'), exact: true }))
    .toBeVisible()
  expect(listen.getByText(REPEATING('A part'), { exact: true }).query()).toBeNull()
})

/** A control's reach for a touch: its box, or its tap area where that reaches further. */
function reach(control: HTMLElement): { width: number; height: number } {
  const box = control.getBoundingClientRect()
  const area = getComputedStyle(control, '::after')
  const areaSize = (value: string) => (area.position === 'absolute' ? parseFloat(value) || 0 : 0)
  return {
    width: Math.max(box.width, areaSize(area.width)),
    height: Math.max(box.height, areaSize(area.height)),
  }
}

it.each([
  // A 390 px wide phone at 200% browser zoom lays out at half the width.
  ['a phone zoomed to 200%', 'touch', { width: 195, height: 422 }],
  ['a narrow window zoomed to 200%', 'pointer', { width: 195, height: 422 }],
  ['a wide short window', 'touch', { width: 720, height: 450 }],
] as const)(
  'keeps every player control on screen and in reach on %s with %s input',
  async (_name, density, frame) => {
    const { db } = await mountPlaying(frame, { density, filed: false })
    await db.recording_loops.put(
      loopRow({
        recording_id: 'r1',
        label: 'Second ending of the high part, played slowly',
        start_ms: 1000,
        end_ms: 5000,
      }),
    )
    await openPractice()
    const controlSelector = 'button, [role="slider"], input, [role="tab"]'
    /** Every control a person can see: in practice, on the page, or in an open panel. A slider's
     * hidden input stands for its track, which takes the touches. */
    const shownControls = () =>
      [...document.querySelectorAll<HTMLElement>(controlSelector)]
        .map((control) => control.closest<HTMLElement>('[data-slider-track]') ?? control)
        .filter(
          (control) =>
            control.getClientRects().length > 0 &&
            !control.closest('[inert], [aria-hidden="true"]') &&
            (practice()!.contains(control) ||
              dialog().element().contains(control) ||
              control.closest('[role="dialog"]') !== null),
        )
    const nameOf = (control: HTMLElement) =>
      control.getAttribute('aria-label') ?? control.textContent?.trim() ?? control.tagName
    // Rects against the viewport, so a clip that hides growth cannot hide a control pushed off.
    const offScreen = () =>
      shownControls()
        .filter((control) => {
          const rect = control.getBoundingClientRect()
          return rect.left < -0.5 || rect.right > frame.width + 0.5
        })
        .map(nameOf)
    const outOfReach = () =>
      density === 'touch'
        ? shownControls()
            .filter((control) => {
              const { width, height } = reach(control)
              return width < 43.5 || height < 43.5
            })
            .map(nameOf)
        : []
    const check = async () => {
      await expect.poll(offScreen).toEqual([])
      expect(outOfReach()).toEqual([])
      expect(document.documentElement.scrollWidth).toBeLessThanOrEqual(frame.width)
    }

    await check()
    for (const name of [SPEED_LABEL, PITCH_LABEL, ISOLATE_LABEL]) {
      await dialog()
        .getByRole('button', { name: new RegExp(`^${name}`) })
        .click()
      await expect.element(page.getByRole('dialog', { name })).toBeVisible()
      await check()
      await userEvent.keyboard('{Escape}')
      await expect.element(page.getByRole('dialog', { name })).not.toBeInTheDocument()
    }

    await openLoopEditing()
    await expect.element(dialog().getByRole('button', { name: DONE, exact: true })).toBeVisible()
    await check()
  },
)
