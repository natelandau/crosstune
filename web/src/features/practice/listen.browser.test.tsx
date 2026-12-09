import { expect, it } from 'vitest'
import { page, userEvent } from 'vitest/browser'
import type { CrosstuneDb } from '../../db/schema'
import { loopRow } from '../../test/rows'
import { SPEED_BADGE, SPEED_LABEL } from '../../ui/player/playerToolCopy'
import {
  REPEAT_LOOP,
  REPEATING,
  STOP_REPEATING,
  STOP_REPEATING_MARK,
  STOPPED_REPEATING,
} from '../player/transportCopy'
import { LISTEN } from '../recording/recordingPageCopy'
import { WAVEFORM_LABEL } from './practiceCopy'
import {
  mountPlaying,
  openLoopEditing,
  openPractice,
  PHONE,
  practice,
  recordingPage,
  WIDE,
} from '../../test/practice'

const speedTool = () => recordingPage().getByRole('button', { name: new RegExp(`^${SPEED_LABEL}`) })
const speedPanel = () => page.getByRole('dialog', { name: SPEED_LABEL })

/** The box of the overlay that holds `dialog`: a popover's surface, or the sheet itself. */
const surfaceOf = (dialog: Element) =>
  (dialog.closest('[data-tool-popover]') ?? dialog).getBoundingClientRect()

/** Whether the panel hangs off the tool's button: over or under it, and across its center. */
function attachedToTool(): boolean {
  const panel = surfaceOf(speedPanel().element())
  const button = speedTool().element().getBoundingClientRect()
  const center = button.left + button.width / 2
  const gap = Math.min(Math.abs(button.top - panel.bottom), Math.abs(panel.top - button.bottom))
  return panel.left <= center && center <= panel.right && gap <= 16
}

/** Whether the panel runs from edge to edge of the window, as a sheet does. */
const spansWindow = () => {
  const { left, right } = speedPanel().element().getBoundingClientRect()
  return left <= 0 && right >= window.innerWidth
}

it('the page opens on Listen with no zoom or clock', async () => {
  await mountPlaying(PHONE)
  await openPractice()
  await expect
    .element(page.getByRole('tab', { name: LISTEN, exact: true }))
    .toHaveAttribute('aria-selected', 'true')
  // No mode tabs sit inside the player.
  expect(practice()!.querySelector('[role="tablist"]')).toBeNull()
  expect(practice()!.querySelector('[data-zoom-control]')).toBeNull()
  expect(practice()!.querySelector('[data-practice-clock]')).toBeNull()
})

it('Speed opens a sheet on the phone frame and keeps playing', async () => {
  const { engine } = await mountPlaying(PHONE, { density: 'touch' })
  await openPractice()
  await expect.poll(() => engine.getState().playing).toBe(true)
  await speedTool().click()
  await expect.element(speedPanel()).toBeVisible()
  await expect.element(speedTool()).toHaveAttribute('aria-expanded', 'true')
  await expect.poll(spansWindow).toBe(true)
  expect(engine.getState().playing).toBe(true)
})

it('Speed opens a popover attached to its button on the wide frame', async () => {
  const { engine } = await mountPlaying(WIDE)
  await openPractice()
  await speedTool().click()
  await expect.element(speedPanel()).toBeVisible()
  await expect.poll(attachedToTool).toBe(true)
  expect(engine.getState().playing).toBe(true)
})

it('a panel open while the frame changes from phone to wide stays open in the new form with its value', async () => {
  await mountPlaying(PHONE, { density: 'touch' })
  await openPractice()
  await speedTool().click()
  const preset = () => speedPanel().getByRole('radio', { name: SPEED_BADGE(75), exact: true })
  await preset().click()
  await expect.element(preset()).toHaveAttribute('aria-checked', 'true')
  await expect.poll(spansWindow).toBe(true)

  await page.viewport(WIDE.width, WIDE.height)
  await expect.poll(attachedToTool).toBe(true)
  await expect.element(preset()).toHaveAttribute('aria-checked', 'true')
  await expect.element(speedTool()).toHaveAccessibleName(`${SPEED_LABEL}, ${SPEED_BADGE(75)}`)
})

it('a recording with no peaks shows the timeline bar as the scrubber and seeks', async () => {
  // The seeded recording has no peaks, so the scrubber is the plain bar.
  const { engine } = await mountPlaying(WIDE)
  await openPractice()
  const scrubber = recordingPage().getByRole('slider', { name: WAVEFORM_LABEL })
  await expect.element(scrubber).toBeVisible()
  const { width, height } = scrubber.element().getBoundingClientRect()
  await scrubber.click({ position: { x: width / 2, y: height / 2 } })
  await expect.poll(() => Math.round(engine.getState().positionMs / 1000)).toBe(30)
})

it.each([
  ['the phone frame', PHONE],
  ['the wide frame', WIDE],
])('Escape closes a panel on %s and puts focus back on its tool', async (_name, frame) => {
  await mountPlaying(frame, { density: frame === PHONE ? 'touch' : 'pointer' })
  await openPractice()
  await speedTool().click()
  await expect.element(speedPanel()).toBeVisible()
  await userEvent.keyboard('{Escape}')
  await expect.element(speedPanel()).not.toBeInTheDocument()
  await expect.element(speedTool()).toHaveFocus()
  await expect.element(speedTool()).toHaveAttribute('aria-expanded', 'false')
})

it('Speed still opens and changes speed while loop editing is open', async () => {
  const { engine } = await mountPlaying(WIDE)
  await openPractice()
  await openLoopEditing()
  await speedTool().click()
  await speedPanel()
    .getByRole('radio', { name: SPEED_BADGE(75), exact: true })
    .click()
  await expect.poll(() => engine.getState().speedPercent).toBe(75)
  await expect.element(speedTool()).toHaveAccessibleName(`${SPEED_LABEL}, ${SPEED_BADGE(75)}`)
})

/** Loops on the seeded recording, each `{ label, startMs, endMs }`. */
async function seedLoops(
  db: CrosstuneDb,
  loops: readonly { label: string; startMs: number; endMs: number }[],
) {
  await db.recording_loops.bulkPut(
    loops.map(({ label, startMs, endMs }, index) =>
      loopRow({
        id: `loop-${index}`,
        recording_id: 'r1',
        label,
        start_ms: startMs,
        end_ms: endMs,
        color: index % 6,
      }),
    ),
  )
}

const A_PART = { label: 'A part', startMs: 10_000, endMs: 20_000 }
const mark = (name: string) => recordingPage().getByRole('button', { name, exact: true })
const repeatingLine = () => recordingPage().getByText(REPEATING(A_PART.label), { exact: true })
const announcement = () => practice()!.querySelector('[data-practice-announcer]')?.textContent
const transportTop = () =>
  practice()!.querySelector('[data-player-transport]')!.getBoundingClientRect().top

it('a tap on a mark repeats that loop and shows Repeating {name}', async () => {
  const { db, engine } = await mountPlaying(WIDE)
  await seedLoops(db, [A_PART])
  await openPractice()
  await mark(REPEAT_LOOP(A_PART.label)).click()
  await expect.poll(() => engine.getState().loop?.id).toBe('loop-0')
  await expect.element(repeatingLine()).toBeVisible()
  await expect.element(mark(STOP_REPEATING_MARK(A_PART.label))).toBeVisible()
})

it("a tap on the repeating loop's mark stops it", async () => {
  const { db, engine } = await mountPlaying(WIDE)
  await seedLoops(db, [A_PART])
  await openPractice()
  await mark(REPEAT_LOOP(A_PART.label)).click()
  await expect.element(repeatingLine()).toBeVisible()
  await mark(STOP_REPEATING_MARK(A_PART.label)).click()
  await expect.poll(() => engine.getState().loop).toBeNull()
  await expect.element(repeatingLine()).not.toBeInTheDocument()
  await expect.element(mark(REPEAT_LOOP(A_PART.label))).toBeVisible()
  await expect.poll(announcement).toBe(STOPPED_REPEATING(A_PART.label))
})

it('✕ plays the whole recording, says which loop stopped, and keeps focus in the player', async () => {
  const { db, engine } = await mountPlaying(WIDE)
  await seedLoops(db, [A_PART])
  await openPractice()
  await mark(REPEAT_LOOP(A_PART.label)).click()
  await recordingPage().getByRole('button', { name: STOP_REPEATING, exact: true }).click()
  await expect.poll(() => engine.getState().loop).toBeNull()
  expect(engine.getState().repeat).toBe(false)
  expect(engine.getState().playing).toBe(true)
  await expect.element(repeatingLine()).not.toBeInTheDocument()
  await expect.poll(announcement).toBe(STOPPED_REPEATING(A_PART.label))
  expect(document.activeElement?.closest('[data-player-transport]')).not.toBeNull()
})

it("the Repeating line's space stays when no loop repeats", async () => {
  const { db } = await mountPlaying(PHONE, { density: 'touch' })
  await seedLoops(db, [A_PART])
  await openPractice()
  await expect.element(mark(REPEAT_LOOP(A_PART.label))).toBeVisible()
  const before = transportTop()
  await mark(REPEAT_LOOP(A_PART.label)).click()
  await expect.element(repeatingLine()).toBeVisible()
  expect(transportTop()).toBe(before)
})

it('a loop wholly outside the trim gets no mark', async () => {
  const trimmed = { trim_start_ms: 30_000, trim_end_ms: 60_000, duration_ms: 30_000 }
  const { db } = await mountPlaying(WIDE, { recording: trimmed })
  const kept = { label: 'B part', startMs: 40_000, endMs: 50_000 }
  await seedLoops(db, [A_PART, kept])
  await openPractice()
  await expect.element(mark(REPEAT_LOOP(kept.label))).toBeVisible()
  await expect.element(mark(REPEAT_LOOP(A_PART.label))).not.toBeInTheDocument()
})

it('twelve 1 s loops in a 3 minute recording give each mark its own target', async () => {
  const minutes3 = { duration_ms: 180_000, source_duration_ms: 180_000 }
  const { db, engine } = await mountPlaying(PHONE, { density: 'touch', recording: minutes3 })
  const loops = Array.from({ length: 12 }, (_, index) => ({
    label: `Loop ${index + 1}`,
    startMs: 60_000 + index * 5000,
    endMs: 61_000 + index * 5000,
  }))
  await seedLoops(db, loops)
  await openPractice()
  await expect.element(mark(REPEAT_LOOP('Loop 12'))).toBeVisible()
  const targets = loops.map(({ label }) =>
    mark(REPEAT_LOOP(label)).element().getBoundingClientRect(),
  )
  for (const [index, target] of targets.entries()) {
    expect(target.width).toBeGreaterThan(0)
    const next = targets[index + 1]
    if (next) expect(target.right).toBeLessThanOrEqual(next.left + 0.5)
  }
  // A tap just past the sixth mark's right edge is nearer the sixth than the seventh.
  const sixth = mark(REPEAT_LOOP('Loop 6'))
  const sixthMark = sixth.element().firstElementChild!.getBoundingClientRect()
  await sixth.click({
    position: { x: sixthMark.right + 1 - targets[5]!.left, y: targets[5]!.height / 2 },
  })
  await expect.poll(() => engine.getState().loop?.id).toBe('loop-5')
})
