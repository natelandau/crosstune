import { expect, it, onTestFinished, vi } from 'vitest'
import { page, userEvent } from 'vitest/browser'
import { loopRow } from '../../test/rows'
import {
  mountPlaying,
  openLoopEditing,
  openPractice,
  PHONE,
  practice,
  recordingPage,
  WIDE,
} from '../../test/practice'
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

const dialog = () => recordingPage()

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
    await expect
      .element(page.getByCss('[data-practice] button[data-name-tab]').first())
      .toBeInTheDocument()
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

it.each([
  ['a 390x844 phone', PHONE],
  ['an 820x1180 iPad', { width: 820, height: 1180 }],
  ['an 1180x820 iPad', { width: 1180, height: 820 }],
] as const)(
  'keeps the tool row on screen in loop mode on %s, above any bottom bar',
  async (_name, frame) => {
    await mountPlaying(frame)
    await openPractice()
    const tools = () =>
      practice()!.querySelector<HTMLElement>('[data-player-tools]')!.getBoundingClientRect()
    await expect.poll(() => tools().height).toBeGreaterThan(0)
    await openLoopEditing()
    await expect.element(dialog().getByRole('button', { name: DONE, exact: true })).toBeVisible()
    const scroller = practice()!.closest<HTMLElement>('[data-pane-scroller]')!
    // A bottom bar floats over the foot of the scroll area, `--float-clearance` tall.
    const clearance = parseFloat(getComputedStyle(scroller).getPropertyValue('--float-clearance'))
    expect(Number.isFinite(clearance)).toBe(true)
    if (frame === PHONE) expect(clearance).toBeGreaterThan(0)
    const visibleBottom = scroller.getBoundingClientRect().bottom - clearance
    expect(tools().bottom).toBeLessThanOrEqual(visibleBottom + 0.5)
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
  await expect.element(page.getByCss('[data-practice]')).not.toBeInTheDocument()
  await expect.poll(() => release.mock.calls.length).toBe(1)
  expect(request).toHaveBeenCalledTimes(1)
})

const shellNav = (name: string) => page.getByCss(`nav[aria-label="${name}"]`)
const scrubber = () =>
  page.getByCss(`[data-practice] [role="slider"][aria-label="${WAVEFORM_LABEL}"]`)

it('keeps playing in place across a frame change, with practice showing', async () => {
  const { engine } = await mountPlaying(WIDE)
  await openPractice()
  await expect.poll(() => engine.getState().playing).toBe(true)
  engine.seek(20_000)
  await expect.poll(() => engine.getState().positionMs).toBe(20_000)

  await page.viewport(PHONE.width, PHONE.height)
  await expect.element(shellNav(TAB_BAR)).toBeInTheDocument()
  // The page folds to its tabs, where Listen, the tab it opened on, shows.
  await expect.element(scrubber()).toBeInTheDocument()
  expect(engine.getState().playing).toBe(true)
  expect(engine.getState().positionMs).toBe(20_000)

  await page.viewport(WIDE.width, WIDE.height)
  await expect.element(shellNav(SIDEBAR)).toBeInTheDocument()
  await expect.element(scrubber()).toBeInTheDocument()
  expect(engine.getState().playing).toBe(true)
  expect(engine.getState().positionMs).toBe(20_000)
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
