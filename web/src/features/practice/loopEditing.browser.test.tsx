import { createRef } from 'react'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { page, userEvent } from 'vitest/browser'
import { addLoop, removeLoop } from '../../commands/loops'
import { LOOP_LIMIT, NO_ROOM } from '../../commands/messages'
import type { CrosstuneDb } from '../../db/schema'
import type { LocalRecordingLoop } from '../../db/types'
import { DONE } from '../../ui/confirmCopy'
import { LOOPS_LABEL, SPEED_LABEL } from '../../ui/player/playerToolCopy'
import { RENAME } from '../lists/listsCopy'
import { REPEAT_LOOP, REPEATING } from '../player/transportCopy'
import { openTestDb } from '../../test/db'
import { fire } from '../../test/gestures'
import { LONG_PRESS_MS } from '../../ui/useLongPress'
import {
  mountPlaying,
  openLoopEditing,
  openPractice,
  practice,
  press,
  recordingPage,
  waveform,
  WIDE,
} from '../../test/practice'
import { renderInPractice } from '../../test/renderInPractice'
import { captureRecording, liveLoops, seedLoop } from '../../test/recordings'
import { loopRow } from '../../test/rows'
import { loopName } from '../../domain/loopModel'
import { LoopEditingControls } from './LoopEditing'
import { LOOP_START } from './LoopHandle'
import { ZOOM_STEP } from './panel'
import { ARROW_LARGE_STEP_MS, ARROW_STEP_MS } from './PracticeWaveform'
import {
  DELETE_LOOP,
  INSIDE_LOOP,
  LOOP_CREATED,
  LOOP_NAME,
  LOOP_NAME_SUGGESTIONS,
  LOOP_NOT_SAVED,
  NEW_LOOP,
  NEXT_LOOP,
  NO_LOOP,
  PREVIOUS_LOOP,
  WAVEFORM_LABEL,
} from './practiceCopy'
import type { LoopPlayback } from './useLoopPlayback'

vi.mock('../../commands/loops', { spy: true })

afterEach(() => {
  vi.restoreAllMocks()
})

// On the page

const button = (name: string) => recordingPage().getByRole('button', { name, exact: true })
const loopsTool = () => recordingPage().getByRole('button', { name: new RegExp(`^${LOOPS_LABEL}`) })
const detail = () => recordingPage().getByRole('slider', { name: WAVEFORM_LABEL })
const layout = () =>
  practice()?.querySelector('[data-player-layout]')?.getAttribute('data-player-layout')
const expectLayout = (layout: string) =>
  expect
    .element(page.getByCss('[data-practice] [data-player-layout]'))
    .toHaveAttribute('data-player-layout', layout)

/** The page on loop editing, paused at `atMs` with the seeded loops read. */
async function openPaused(
  loops: readonly { label: string; startMs: number; endMs: number }[] = [],
  { atMs = 30_000, density }: { atMs?: number; density?: 'touch' | 'pointer' } = {},
) {
  const mounted = await mountPlaying(WIDE, { density })
  const ids = []
  for (const { label, startMs, endMs } of loops) {
    ids.push(await seedLoop(mounted.db, 'r1', startMs, endMs, { label }))
  }
  await openPractice()
  press(' ')
  await expect.poll(() => mounted.engine.getState().playing).toBe(false)
  await openLoopEditing()
  mounted.engine.seek(atMs)
  await expect.poll(() => mounted.engine.getState().positionMs).toBe(atMs)
  return { ...mounted, ids }
}

/**
 * A touch held still on the detail's center for the long-press time, still down. Returns the
 * lift. The hold runs on fake timeouts so no test waits half a second.
 */
function hold(): () => void {
  const element = detail().element()
  const rect = element.getBoundingClientRect()
  const at = { x: rect.left + rect.width / 2, y: rect.top + rect.height / 2 }
  const target = document.elementFromPoint(at.x, at.y) ?? element
  vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
  try {
    fire(target, 'pointerdown', at, 'touch')
    vi.advanceTimersByTime(LONG_PRESS_MS)
  } finally {
    vi.useRealTimers()
  }
  return () => fire(target, 'pointerup', at, 'touch')
}

const A_PART = { label: 'A part', startMs: 10_000, endMs: 20_000 }
const B_PART = { label: 'B part', startMs: 40_000, endMs: 50_000 }

it('Loops opens editing with the tool row still shown and Loops pressed', async () => {
  await mountPlaying(WIDE)
  await openPractice()
  await openLoopEditing()
  expect(layout()).toBe('loops')
  await expect.element(loopsTool()).toHaveAttribute('aria-pressed', 'true')
  await expect
    .element(recordingPage().getByRole('button', { name: new RegExp(`^${SPEED_LABEL}`) }))
    .toBeVisible()
  await expect.element(detail()).toBeVisible()
  expect(practice()!.querySelector('[data-overview]')).not.toBeNull()
  expect(practice()!.querySelector('[data-practice-clock]')).not.toBeNull()
})

it('Delete Loop deletes the selected loop, and is off with none selected', async () => {
  const { db, engine } = await openPaused([A_PART, B_PART])
  await expect.element(button(DELETE_LOOP)).toHaveAttribute('aria-disabled', 'true')
  await button(NEXT_LOOP).click()
  await expect.poll(() => engine.getState().positionMs).toBe(A_PART.startMs)
  await expect.element(button(DELETE_LOOP)).not.toHaveAttribute('aria-disabled')
  await button(DELETE_LOOP).click()
  await expect.poll(async () => (await liveLoops(db, 'r1')).length).toBe(1)
  // With none selected the button turns off but keeps focus.
  await expect.element(button(DELETE_LOOP)).toHaveAttribute('aria-disabled', 'true')
  await expect.element(button(DELETE_LOOP)).toHaveFocus()
})

it('deleting the last loop puts focus on New Loop', async () => {
  const { db } = await openPaused([A_PART])
  await button(NEXT_LOOP).click()
  await button(DELETE_LOOP).click()
  await expect.poll(async () => (await liveLoops(db, 'r1')).length).toBe(0)
  await expect.element(button(NEW_LOOP)).toHaveFocus()
})

it.each([
  ['Escape', () => press('Escape')],
  ['Done', () => button(DONE).click()],
  ['the Loops button', () => loopsTool().click()],
])('leaving loop mode with no loops by %s leaves no loop controls', async (_way, leave) => {
  await openPaused()
  await expect.element(button(NEW_LOOP)).toBeVisible()
  await leave()
  await expectLayout('listen')
  await expect.element(loopsTool()).toHaveAttribute('aria-pressed', 'false')
  await expect.element(button(NEW_LOOP)).not.toBeInTheDocument()
  await expect.element(button(DONE)).not.toBeInTheDocument()
  await expect
    .element(page.getByCss('[data-practice] [data-loop-editing-row]'))
    .not.toBeInTheDocument()
  expect(practice()).not.toBeNull()
})

it('puts the switcher, the loop times, and the loop buttons on one line on a wide page', async () => {
  const { engine, ids } = await openPaused([A_PART], { atMs: 15_000 })
  await button(NEXT_LOOP).click()
  await expect.poll(() => engine.getState().loop?.id).toBe(ids[0])
  const times = () => practice()!.querySelector('[data-loop-times]')
  await expect.element(page.getByCss('[data-practice] [data-loop-times]')).toBeInTheDocument()
  const shareLine = (a: Element, b: Element) => {
    const [p, q] = [a.getBoundingClientRect(), b.getBoundingClientRect()]
    return p.top < q.bottom && q.top < p.bottom
  }
  await expect
    .poll(() =>
      [NEXT_LOOP, NEW_LOOP, DELETE_LOOP, DONE].map((name) =>
        shareLine(times()!, button(name).element()),
      ),
    )
    .toEqual([true, true, true, true])
})

it('leaves focus where the person left it when the last loop goes', async () => {
  const { db, ids } = await openPaused([A_PART])
  const newLoop = button(NEW_LOOP).element() as HTMLElement
  newLoop.focus()
  // Clicking empty page space blurs toward nothing.
  newLoop.blur()
  await new Promise(requestAnimationFrame)
  await removeLoop(db, ids[0]!)
  await expect.element(button(NEW_LOOP)).toHaveTextContent(NEW_LOOP)
  await new Promise(requestAnimationFrame)
  expect(document.activeElement).toBe(document.body)
})

it('loop mode has no Set Start or Set End button; the handles and keys set a loop', async () => {
  const { engine, ids } = await openPaused([A_PART], { atMs: 15_000 })
  await button(NEXT_LOOP).click()
  await expect.poll(() => engine.getState().loop?.id).toBe(ids[0])
  await expect.element(button(DONE)).toBeVisible()
  expect(
    recordingPage()
      .getByRole('button', { name: /^Set (Start|End)$/i })
      .elements(),
  ).toEqual([])
})

it('Escape during a handle drag leaves loop mode, drops the drag, and leaves Loops not pressed', async () => {
  const { db, engine, ids } = await openPaused([A_PART], { atMs: 15_000 })
  await button(NEXT_LOOP).click()
  await expect.poll(() => engine.getState().loop?.id).toBe(ids[0])
  engine.seek(15_000)
  await expect.poll(() => engine.getState().positionMs).toBe(15_000)
  const handle = recordingPage().getByRole('slider', { name: LOOP_START }).element()
  const box = handle.getBoundingClientRect()
  const at = { x: box.left + box.width / 2, y: box.top + box.height / 2 }
  fire(handle, 'pointerdown', at)
  fire(handle, 'pointermove', { x: at.x - 30, y: at.y })
  fire(handle, 'pointermove', { x: at.x - 60, y: at.y })
  // The drag draws ahead of its write, and the repeating loop follows it.
  await expect.poll(() => engine.loopRange?.fromS).toBeLessThan(A_PART.startMs / 1000)

  press('Escape')
  await expectLayout('listen')
  await expect.element(loopsTool()).toHaveAttribute('aria-pressed', 'false')
  await expect
    .element(recordingPage().getByRole('slider', { name: LOOP_START }))
    .not.toBeInTheDocument()
  await expect.element(button(DONE)).not.toBeInTheDocument()
  await expect.poll(() => engine.loopRange?.fromS).toBe(A_PART.startMs / 1000)
  // A lift after leaving writes nothing.
  fire(handle, 'pointerup', { x: at.x - 60, y: at.y })
  await new Promise(requestAnimationFrame)
  expect(await liveLoops(db, 'r1')).toEqual([
    expect.objectContaining({ start_ms: A_PART.startMs, end_ms: A_PART.endMs }),
  ])
  expect(engine.getState().loop?.id).toBe(ids[0])
})

it('New Loop places a loop around the playhead and selects it', async () => {
  const { db, engine } = await openPaused()
  await button(NEW_LOOP).click()
  await expect.poll(async () => (await liveLoops(db, 'r1')).length).toBe(1)
  const [made] = await liveLoops(db, 'r1')
  expect(made).toMatchObject({ start_ms: 26_000, end_ms: 34_000 })
  await expect.poll(() => engine.getState().loop?.id).toBe(made!.id)
  await expect.element(button(DELETE_LOOP)).toBeVisible()
})

it('New Loop with the playhead inside a loop selects that loop', async () => {
  const { db, engine, ids } = await openPaused([A_PART], { atMs: 15_000 })
  await button(NEW_LOOP).click()
  await expect.poll(() => engine.getState().loop?.id).toBe(ids[0])
  expect(await liveLoops(db, 'r1')).toHaveLength(1)
  await expect.element(button(DELETE_LOOP)).toBeVisible()
})

it('the switcher steps through each loop and No loop', async () => {
  const { engine, ids } = await openPaused([A_PART, B_PART])
  const shown = () => engine.getState().loop?.id ?? null
  await button(NEXT_LOOP).click()
  await expect.poll(shown).toBe(ids[0])
  await button(NEXT_LOOP).click()
  await expect.poll(shown).toBe(ids[1])
  await button(NEXT_LOOP).click()
  await expect.poll(shown).toBeNull()
  await expect
    .poll(() => practice()!.querySelector('[data-loop-switcher]')?.textContent)
    .toBe(NO_LOOP)
  await button(PREVIOUS_LOOP).click()
  await expect.poll(shown).toBe(ids[1])
})

it.each([
  ['Done', () => button(DONE).click()],
  ['a second tap on Loops', () => loopsTool().click()],
])('%s returns to Listen and the loop keeps repeating', async (_way, leave) => {
  const { engine, ids } = await openPaused([A_PART])
  await button(NEXT_LOOP).click()
  await expect.poll(() => engine.getState().loop?.id).toBe(ids[0])
  await leave()
  await expectLayout('listen')
  await expect.element(loopsTool()).toHaveAttribute('aria-pressed', 'false')
  await expect.element(loopsTool()).toHaveFocus()
  expect(engine.getState().loop?.id).toBe(ids[0])
  await expect
    .element(recordingPage().getByText(REPEATING(A_PART.label), { exact: true }))
    .toBeVisible()
})

it.each([
  ['a long press', 'touch', async () => hold()],
  ['a right-click', 'pointer', () => detail().click({ button: 'right' })],
] as const)('%s on a loop offers Rename and Delete Loop', async (_gesture, density, openMenu) => {
  const { db, ids } = await openPaused([A_PART, B_PART], { atMs: 15_000, density })
  const lift = await openMenu()
  // A long press acts while the finger is still down.
  await expect.element(page.getByRole('menuitem', { name: RENAME })).toBeVisible()
  lift?.()
  await page.getByRole('menuitem', { name: DELETE_LOOP }).click()
  await expect
    .poll(async () => (await liveLoops(db, 'r1')).map((loop) => loop.id))
    .toEqual([ids[1]])
})

it('a long press outside every loop lifts as a tap and selects none', async () => {
  const { engine, ids } = await openPaused([A_PART], { density: 'touch' })
  await button(NEXT_LOOP).click()
  await expect.poll(() => engine.getState().loop?.id).toBe(ids[0])
  engine.seek(40_000)
  await expect.poll(() => engine.getState().positionMs).toBe(40_000)
  const lift = hold()
  expect(page.getByRole('menuitem', { name: RENAME }).query()).toBeNull()
  lift()
  await expect.poll(() => engine.getState().loop).toBeNull()
})

it('N with the playhead inside a loop says which loop it is in', async () => {
  const { db } = await openPaused([A_PART], { atMs: 15_000 })
  press('n')
  await expect
    .poll(() => practice()?.querySelector('[data-practice-announcer]')?.textContent)
    .toBe(INSIDE_LOOP(A_PART.label))
  expect(await liveLoops(db, 'r1')).toHaveLength(1)
})

it("Rename from a loop's menu opens its name field", async () => {
  const { ids } = await openPaused([A_PART], { atMs: 15_000 })
  await detail().click({ button: 'right' })
  await page.getByRole('menuitem', { name: RENAME }).click()
  const field = page.getByRole('textbox', { name: LOOP_NAME })
  await expect.element(field).toHaveFocus()
  await expect.element(field).toHaveValue(A_PART.label)
  expect(practice()!.querySelector(`[data-name-tab="${ids[0]}"]`)).toBeNull()
})

// The keyboard, from Listen

/** The page on Listen, paused at `atMs` with the seeded loops read and the first one selected. */
async function openListenPaused(loops = [A_PART], atMs = 30_000) {
  const mounted = await mountPlaying(WIDE)
  const ids = []
  for (const { label, startMs, endMs } of loops) {
    ids.push(await seedLoop(mounted.db, 'r1', startMs, endMs, { label }))
  }
  await openPractice()
  // The digit keys act only once the loops are read, which their marks show.
  for (const { label } of loops) {
    await expect
      .element(recordingPage().getByRole('button', { name: REPEAT_LOOP(label), exact: true }))
      .toBeVisible()
  }
  press(' ')
  await expect.poll(() => mounted.engine.getState().playing).toBe(false)
  mounted.engine.seek(atMs)
  await expect.poll(() => mounted.engine.getState().positionMs).toBe(atMs)
  return { ...mounted, ids }
}

const pxPerS = () => Number(waveform()?.dataset.pxPerS)

it('in Listen, N opens loop editing and adds a loop', async () => {
  const { db } = await openListenPaused([])
  expect(layout()).toBe('listen')
  press('n')
  await expectLayout('loops')
  await expect.poll(async () => (await liveLoops(db, 'r1')).length).toBe(1)
})

it('in Listen, ctrl or cmd plus = opens loop editing and zooms', async () => {
  await openListenPaused([])
  await openLoopEditing()
  const fitted = pxPerS()
  await button(DONE).click()
  await expectLayout('listen')
  const event = press('=', { ctrlKey: true })
  expect(event.defaultPrevented).toBe(true)
  await expectLayout('loops')
  await expect.poll(pxPerS).toBeCloseTo(fitted * ZOOM_STEP, 3)
})

it.each([
  ['N', 'n', false],
  [']', ']', true],
  ['Delete', '{Delete}', true],
  ['ctrl plus =', '{Control>}={/Control}', false],
])(
  'in Listen, %s with focus on the scrubber leaves focus on the detail waveform',
  async (_name, keys, needsLoop) => {
    const { engine, ids } = await openListenPaused(needsLoop ? [A_PART] : [])
    if (needsLoop) {
      press('1')
      await expect.poll(() => engine.getState().loop?.id).toBe(ids[0])
    }
    ;(detail().element() as HTMLElement).focus()
    await userEvent.keyboard(keys)
    await expectLayout('loops')
    await expect.element(detail()).toHaveFocus()
  },
)

it('in Listen, Delete with focus on the Loops tool leaves focus on the detail waveform', async () => {
  const { db, engine, ids } = await openListenPaused([A_PART], A_PART.startMs + 2000)
  press('1')
  await expect.poll(() => engine.getState().loop?.id).toBe(ids[0])
  ;(loopsTool().element() as HTMLElement).focus()
  press('Delete')
  await expectLayout('loops')
  await expect.poll(async () => (await liveLoops(db, 'r1')).length).toBe(0)
  await expect.element(detail()).toHaveFocus()
})

it.each(['[', ']', 'Delete', 'Enter'])(
  'in Listen, %s does nothing with no loop selected, and opens loop editing on a selected loop',
  async (key) => {
    const { db, engine, ids } = await openListenPaused([A_PART], A_PART.startMs + 2000)
    expect(layout()).toBe('listen')
    press(key)
    await new Promise(requestAnimationFrame)
    expect(layout()).toBe('listen')
    expect(engine.getState().loop).toBeNull()
    expect(await liveLoops(db, 'r1')).toEqual([
      expect.objectContaining({ start_ms: A_PART.startMs, end_ms: A_PART.endMs }),
    ])

    press('1')
    await expect.poll(() => engine.getState().loop?.id).toBe(ids[0])
    // Digit 1 seeks to the loop's start, so move the playhead inside the loop for the edge keys.
    const insideMs = A_PART.startMs + 2000
    engine.seek(insideMs)
    await expect.poll(() => engine.getState().positionMs).toBe(insideMs)
    press(key)
    await expectLayout('loops')
    if (key === '[' || key === ']') {
      const edge = key === '[' ? 'start_ms' : 'end_ms'
      await expect.poll(async () => (await liveLoops(db, 'r1'))[0]![edge]).toBe(insideMs)
    } else if (key === 'Delete') {
      await expect.poll(async () => (await liveLoops(db, 'r1')).length).toBe(0)
    } else if (key === 'Enter') {
      await expect.element(page.getByRole('textbox', { name: LOOP_NAME })).toHaveFocus()
    }
  },
)

it.each(['listen', 'loops'])('Space and arrows act the same in %s', async (where) => {
  const { engine } = await openListenPaused()
  if (where === 'loops') await openLoopEditing()
  expect(layout()).toBe(where)
  press('ArrowRight')
  await expect.poll(() => engine.getState().positionMs).toBe(30_000 + ARROW_STEP_MS)
  press('ArrowLeft', { shiftKey: true })
  await expect
    .poll(() => engine.getState().positionMs)
    .toBe(30_000 + ARROW_STEP_MS - ARROW_LARGE_STEP_MS)
  press(' ')
  await expect.poll(() => engine.getState().playing).toBe(true)
  expect(layout()).toBe(where)
})

it('Escape with a rename open in loop editing while a loop repeats cancels only the rename', async () => {
  const { engine, ids } = await openPaused([A_PART], { atMs: 15_000 })
  await button(NEXT_LOOP).click()
  await expect.poll(() => engine.getState().loop?.id).toBe(ids[0])
  press('Enter')
  const field = page.getByRole('textbox', { name: LOOP_NAME })
  await expect.element(field).toHaveFocus()
  await userEvent.keyboard('{Escape}')
  await expect.element(field).not.toBeInTheDocument()
  expect(layout()).toBe('loops')
  expect(engine.getState().loop?.id).toBe(ids[0])
})

it.each([false, true])(
  'Escape with a tool panel open closes only the panel, loop editing open: %s',
  async (editing) => {
    const { engine, ids } = await openListenPaused([A_PART], 15_000)
    press('1')
    await expect.poll(() => engine.getState().loop?.id).toBe(ids[0])
    if (editing) await openLoopEditing()
    await recordingPage()
      .getByRole('button', { name: new RegExp(`^${SPEED_LABEL}`) })
      .click()
    const panel = page.getByRole('dialog', { name: SPEED_LABEL })
    await expect.element(panel).toBeVisible()
    await userEvent.keyboard('{Escape}')
    await expect.element(panel).not.toBeInTheDocument()
    expect(layout()).toBe(editing ? 'loops' : 'listen')
    expect(engine.getState().loop?.id).toBe(ids[0])
  },
)

it('Escape leaves loop editing, then stops the loop, and puts focus on Loops', async () => {
  const { engine, ids } = await openPaused([A_PART], { atMs: 15_000 })
  await button(NEXT_LOOP).click()
  await expect.poll(() => engine.getState().loop?.id).toBe(ids[0])
  press('Escape')
  await expectLayout('listen')
  await expect.element(loopsTool()).toHaveFocus()
  expect(engine.getState().loop?.id).toBe(ids[0])
  press('Escape')
  await expect.poll(() => engine.getState().loop).toBeNull()
})

// The editing row on its own

describe('the editing row', () => {
  let db: CrosstuneDb
  beforeEach(() => {
    db = openTestDb()
  })

  const BOUNDS = { startMs: 0, endMs: 60_000 }

  function row(id: string, start_ms: number, end_ms: number, label: string | null = null) {
    return loopRow({ id, start_ms, end_ms, label })
  }

  function setup({
    loops = [],
    playheadMs = 30_000,
    selectedId = null,
    renamingId = null,
    bounds = BOUNDS,
    partStructure = null,
    canCreate = true,
    onCommand,
  }: {
    loops?: LocalRecordingLoop[]
    playheadMs?: number
    selectedId?: string | null
    renamingId?: string | null
    bounds?: { startMs: number; endMs: number }
    partStructure?: string | null
    canCreate?: boolean
    onCommand?: () => number
  } = {}) {
    const playback: LoopPlayback = { selectedId, select: vi.fn(), hold: vi.fn() }
    const handlers = { onError: vi.fn(), announce: vi.fn(), onDone: vi.fn() }
    const ui = (recordingId: string) => (
      <LoopEditingControls
        recordingId={recordingId}
        loops={loops}
        playback={playback}
        playheadMs={playheadMs}
        bounds={bounds}
        renamingId={renamingId}
        partStructure={partStructure}
        nameOf={(loop) => loopName(loop.label ?? null, loop.start_ms, bounds.startMs)}
        canCreate={canCreate}
        canSwitch
        attention={false}
        newLoopRef={createRef()}
        times={null}
        // With nothing scrolling, the playhead settles where it is.
        onCommand={onCommand ?? (() => playheadMs)}
        onSuggestion={() => {}}
        onReveal={() => {}}
        onSwitch={() => {}}
        {...handlers}
      />
    )
    return { playback, ui, ...handlers }
  }

  const rowButton = (name: string) => page.getByRole('button', { name, exact: true })

  /** The element `name`'s button points `aria-describedby` at. */
  function describedBy(name: string): HTMLElement | null {
    const id = rowButton(name).element().getAttribute('aria-describedby')
    return id ? document.getElementById(id) : null
  }

  /** Clipped to nothing on screen while a screen reader still reads it. */
  async function expectHidden(element: HTMLElement) {
    await expect
      .poll(() => {
        const { width, height } = element.getBoundingClientRect()
        return width * height
      })
      .toBeLessThanOrEqual(1)
  }

  it.each([
    [
      'with no room',
      NO_ROOM,
      { playheadMs: 10_000, loops: [row('a', 0, 9_800), row('b', 10_200, 20_000)] },
    ],
    [
      'at 100 loops',
      LOOP_LIMIT,
      {
        loops: Array.from({ length: 100 }, (_, i) => row(`l${i}`, i * 1000, i * 1000 + 600)),
        playheadMs: 150_000,
        bounds: { startMs: 0, endMs: 200_000 },
      },
    ],
  ])('turns New Loop off %s and tells assistive tech, out of sight', async (_why, reason, at) => {
    const t = setup(at)
    renderInPractice(t.ui('rec'), { db })
    await expect.element(rowButton(NEW_LOOP)).toHaveAttribute('aria-disabled', 'true')
    await expect.poll(() => describedBy(NEW_LOOP)?.textContent).toBe(reason)
    await expectHidden(describedBy(NEW_LOOP)!)
  })

  it.each([
    ['phone-wide', 320],
    ['wide', 640],
  ])('puts the row in the DOM in the order it reads on screen on a %s row', async (_, width) => {
    const t = setup({ loops: [row('a', 0, 9_800)], selectedId: 'a' })
    renderInPractice(<div style={{ width }}>{t.ui('rec')}</div>, { db })
    await expect.element(rowButton(DONE)).toBeVisible()
    const controls = [
      ...document
        .querySelector('[data-loop-editing-row]')!
        .firstElementChild!.querySelectorAll('button'),
      // A control the other layout draws is out of the page and out of the tab order.
    ].filter((button) => button.getClientRects().length > 0)
    const center = (element: Element) => {
      const box = element.getBoundingClientRect()
      return { x: box.left + box.width / 2, y: box.top + box.height / 2 }
    }
    // Top to bottom, then left to right within a line.
    const read = [...controls].sort((a, b) => {
      const [p, q] = [center(a), center(b)]
      return Math.abs(p.y - q.y) > 8 ? p.y - q.y : p.x - q.x
    })
    expect(controls.length).toBe(5)
    expect(controls).toEqual(read)
  })

  it('with no loops offers New Loop by its visible name and no Delete Loop', async () => {
    const t = setup()
    renderInPractice(t.ui('rec'), { db })
    await expect.element(rowButton(NEW_LOOP)).toHaveTextContent(NEW_LOOP)
    expect(rowButton(DELETE_LOOP).query()).toBeNull()
  })

  it('turns New Loop off with no reason while there is no audio', async () => {
    const t = setup({ canCreate: false })
    renderInPractice(t.ui('rec'), { db })
    await expect.element(rowButton(NEW_LOOP)).toHaveAttribute('aria-disabled', 'true')
    await expect.element(rowButton(NEW_LOOP)).not.toHaveAttribute('aria-describedby')
  })

  it('announces Loop created', async () => {
    const recordingId = await captureRecording(db, { durationMs: 60_000 })
    const t = setup()
    renderInPractice(t.ui(recordingId), { db })
    await rowButton(NEW_LOOP).click()
    await expect.poll(() => t.announce).toHaveBeenCalledWith(LOOP_CREATED)
  })

  it('places a new loop where onCommand says the playhead settled', async () => {
    const recordingId = await captureRecording(db, { durationMs: 60_000 })
    const onCommand = vi.fn(() => 40_000)
    const t = setup({ playheadMs: 30_000, onCommand })
    renderInPractice(t.ui(recordingId), { db })
    await rowButton(NEW_LOOP).click()
    await expect.poll(async () => (await liveLoops(db, recordingId)).length).toBe(1)
    expect(onCommand).toHaveBeenCalledTimes(1)
    const [made] = await liveLoops(db, recordingId)
    expect(made).toMatchObject({ start_ms: 36_000, end_ms: 44_000 })
  })

  it('reports a failed create as not saved', async () => {
    vi.mocked(addLoop).mockRejectedValueOnce(new Error('disk full'))
    const t = setup()
    renderInPractice(t.ui('rec'), { db })
    await rowButton(NEW_LOOP).click()
    await expect.poll(() => t.onError.mock.calls.length).toBe(1)
    expect(t.onError).toHaveBeenCalledWith(LOOP_NOT_SAVED)
  })

  it.each([NO_ROOM, LOOP_LIMIT])(
    'reports a create refused with %s in its own words',
    async (why) => {
      vi.mocked(addLoop).mockRejectedValueOnce(new Error(why))
      const t = setup()
      renderInPractice(t.ui('rec'), { db })
      await rowButton(NEW_LOOP).click()
      await expect.poll(() => t.onError.mock.calls.length).toBe(1)
      expect(t.onError).toHaveBeenCalledWith(why)
    },
  )

  it('reports a failed delete as not saved', async () => {
    vi.mocked(removeLoop).mockRejectedValueOnce(new Error('disk full'))
    const t = setup({ loops: [row('a', 20_000, 40_000)], selectedId: 'a' })
    renderInPractice(t.ui('rec'), { db })
    await rowButton(DELETE_LOOP).click()
    await expect.poll(() => t.onError.mock.calls.length).toBe(1)
    expect(t.onError).toHaveBeenCalledWith(LOOP_NOT_SAVED)
  })

  it('offers part suggestions while a rename is open', async () => {
    const t = setup({ loops: [row('a', 1000, 5000)], renamingId: 'a', partStructure: 'AABB' })
    renderInPractice(t.ui('rec'), { db })
    await expect.element(page.getByRole('group', { name: LOOP_NAME_SUGGESTIONS })).toBeVisible()
    await expect.element(rowButton('A part')).toBeVisible()
    await expect.element(rowButton('B part')).toBeVisible()
  })

  it('offers no suggestions when no rename is open', async () => {
    const t = setup({ loops: [row('a', 1000, 5000)], partStructure: 'AABB' })
    renderInPractice(t.ui('rec'), { db })
    await expect.element(rowButton(NEW_LOOP)).toBeVisible()
    await expect.element(page.getByText('A part')).not.toBeInTheDocument()
  })
})
