import { ISOLATE_LABEL, SPEED_LABEL } from '../../ui/player/playerToolCopy'
import { expect, it, vi } from 'vitest'
import { page, userEvent } from 'vitest/browser'
import { removeLoop, updateLoop } from '../../commands/loops'
import { PAUSE } from '../player/transportCopy'
import { LOCKED_LOOPS_NOTICE, LOOP_CREATED, LOOP_NAME, SET_END, SET_START } from './practiceCopy'
import { PITCH, PITCH_PAUSES_ON_LOCK } from './PitchPanel'
import { TRIM } from './trimCopy'
import { OFFLINE } from '../../sync/labels'
import { liveLoops, seedLoop } from '../../test/recordings'
import { MORE_ACTIONS } from '../../ui/menuCopy'
import { GO_TO_TUNE } from '../recordings/recordingNames'
import { fakePlaybackEngine, fakeStage } from '../../test/providers'
import { isAppleTouch } from '../../platform/appleTouch'
import {
  mountPlaying,
  openButton,
  openLoopEditing,
  openPractice,
  PHONE,
  practice,
  recordingPage,
  press,
  WIDE,
} from '../../test/practice'

vi.mock('../../platform/appleTouch', { spy: true })
vi.mock('../../commands/loops', { spy: true })

/** A player tool's button, named by its tool and value. */
const tool = (name: string) => recordingPage().getByRole('button', { name: new RegExp(`^${name}`) })

const announced = () => practice()?.querySelector('[data-practice-announcer]')?.textContent ?? ''

it("opens from the dock's Expand on wide", async () => {
  await mountPlaying(WIDE)
  await openPractice()
  await expect.element(recordingPage()).toBeVisible()
})

it('plays and pauses with Space', async () => {
  const { engine } = await mountPlaying(WIDE)
  await openPractice()
  await expect.poll(() => engine.getState().playing).toBe(true)
  press(' ')
  await expect.poll(() => engine.getState().playing).toBe(false)
  press(' ')
  await expect.poll(() => engine.getState().playing).toBe(true)
})

it('creates a loop with N and says so', async () => {
  const { db } = await mountPlaying(WIDE)
  await openPractice()
  press('n')
  await expect.poll(announced).toBe(LOOP_CREATED)
  await expect.poll(async () => (await liveLoops(db, 'r1')).length).toBe(1)
})

it("moves the selected loop's edges to the playhead with Set start and Set end", async () => {
  const { db, engine } = await mountPlaying(WIDE)
  await seedLoop(db, 'r1', 5000, 8000, { label: 'A part' })
  await openPractice()
  press(' ')
  await expect.poll(() => engine.getState().playing).toBe(false)
  const setStart = page.getByRole('button', { name: SET_START })
  const setEnd = page.getByRole('button', { name: SET_END })
  await openLoopEditing()
  await expect.element(setStart).toHaveAttribute('aria-disabled', 'true')
  await expect.element(setEnd).toHaveAttribute('aria-disabled', 'true')
  press('1')
  await expect.poll(() => engine.getState().loop).not.toBeNull()
  await expect.element(setStart).not.toHaveAttribute('aria-disabled')
  engine.seek(6000)
  await setStart.click()
  await expect.poll(async () => (await liveLoops(db, 'r1'))[0]?.start_ms).toBe(6000)
  // The moved loop reaches the engine before the playhead leaves it, or Repeat would bring it back.
  await expect.poll(() => engine.loopRange?.fromS).toBe(6)
  engine.seek(12_000)
  await expect.poll(() => engine.getState().positionMs).toBe(12_000)
  await setEnd.click()
  await expect.poll(async () => (await liveLoops(db, 'r1'))[0]?.end_ms).toBe(12_000)
  expect((await liveLoops(db, 'r1'))[0]?.start_ms).toBe(6000)
  // With its loop gone the button turns off but keeps focus, and a press does nothing.
  await expect.element(setEnd).toHaveFocus()
  await removeLoop(db, (await liveLoops(db, 'r1'))[0]!.id)
  await expect.element(setEnd).toHaveAttribute('aria-disabled', 'true')
  await expect.element(setEnd).toHaveFocus()
  const writes = vi.mocked(updateLoop).mock.calls.length
  await userEvent.keyboard('{Enter}')
  await expect.element(setEnd).toHaveFocus()
  expect(vi.mocked(updateLoop).mock.calls.length).toBe(writes)
})

it('names a loop from a suggestion chip with one write, over a half-typed name', async () => {
  const { db, engine } = await mountPlaying(PHONE)
  await db.tunes.update('t1', { part_structure: 'AABB' })
  const loop = await seedLoop(db, 'r1', 5000, 8000)
  await openPractice()
  await openLoopEditing()
  press(' ')
  await expect.poll(() => engine.getState().playing).toBe(false)
  press('1')
  await expect.poll(() => engine.getState().loop?.id).toBe(loop)
  press('Enter')
  const name = page.getByRole('textbox', { name: LOOP_NAME })
  await expect.element(name).toHaveFocus()
  await userEvent.keyboard('typed')
  await page.getByRole('button', { name: 'B part', exact: true }).click()
  await expect.poll(async () => (await db.recording_loops.get(loop))?.label).toBe('B part')
  await expect.element(name).not.toBeInTheDocument()
  expect(updateLoop).toHaveBeenCalledOnce()
})

it('steps out of the loop with Escape and stays on the page, still playing', async () => {
  const { engine } = await mountPlaying(WIDE)
  await openPractice()
  press('n')
  await expect.poll(() => engine.getState().loop).not.toBeNull()

  // N opened loop editing, which Escape leaves before it stops the loop.
  press('Escape')
  await expect
    .poll(() =>
      practice()?.querySelector('[data-player-layout]')?.getAttribute('data-player-layout'),
    )
    .toBe('listen')
  press('Escape')
  await expect.poll(() => engine.getState().loop).toBeNull()
  press('Escape')
  await expect.element(recordingPage()).toBeVisible()
  expect(practice()).not.toBeNull()
  await expect
    .element(recordingPage().getByRole('button', { name: PAUSE, exact: true }))
    .toBeVisible()
  await expect.poll(() => engine.getState().playing).toBe(true)
})

it('shows Trim disabled in More while offline', async () => {
  const { db } = await mountPlaying(WIDE, { ready: true })
  // Offline, and this device no longer holds the recording's audio, so Trim has nothing to edit.
  vi.spyOn(navigator, 'onLine', 'get').mockReturnValue(false)
  window.dispatchEvent(new Event('offline'))
  await db.recording_files.update('r1', { blob: undefined })
  await openButton().click()
  const dialog = recordingPage()
  await dialog.getByRole('button', { name: MORE_ACTIONS }).click()
  const trim = page.getByRole('menuitem', { name: TRIM })
  await expect.element(trim).toHaveAttribute('aria-disabled', 'true')
  await expect.element(trim).toHaveTextContent(OFFLINE)
})

it('engages the isolate stage while the Isolate panel is open, and not after', async () => {
  const stage = fakeStage()
  await mountPlaying(PHONE, {
    playbackEngine: fakePlaybackEngine(undefined, undefined, async () => stage.stage),
  })
  const engaged = stage.setEngaged
  await openPractice()
  await tool(ISOLATE_LABEL).click()
  await expect.poll(() => engaged.mock.lastCall).toEqual([true])
  await userEvent.keyboard('{Escape}')
  await expect.element(page.getByRole('dialog', { name: ISOLATE_LABEL })).not.toBeInTheDocument()
  await expect.poll(() => engaged.mock.lastCall).toEqual([false])
})

it("goes to the recording's tune from More, leaving the page", async () => {
  const { router } = await mountPlaying(WIDE)
  await router.navigate('/recordings')
  await openPractice()
  await recordingPage().getByRole('button', { name: MORE_ACTIONS }).click()
  await page.getByRole('menuitem', { name: GO_TO_TUNE }).click()
  await expect.poll(practice).toBeNull()
  await expect.poll(() => router.state.location.pathname).toBe('/catalog/t1')
})

it('says loops repeat only while the screen is on, on an iPhone or iPad with a loop selected', async () => {
  vi.mocked(isAppleTouch).mockReturnValue(true)
  const { engine } = await mountPlaying(PHONE)
  await openPractice()
  const notice = () => practice()!.querySelector<HTMLElement>('[data-locked-loops]')
  await expect.poll(() => notice()?.getAttribute('aria-hidden')).toBe('true')
  press('n')
  await expect.poll(() => engine.getState().loop).not.toBeNull()
  await expect.poll(() => notice()?.hasAttribute('aria-hidden')).toBe(false)
  await expect.element(page.getByText(LOCKED_LOOPS_NOTICE)).toBeVisible()
})

it('leaves the locked-screen notice out elsewhere', async () => {
  vi.mocked(isAppleTouch).mockReturnValue(false)
  const { engine } = await mountPlaying(PHONE)
  await openPractice()
  press('n')
  await expect.poll(() => engine.getState().loop).not.toBeNull()
  await expect.poll(() => practice()!.querySelector('[data-locked-loops]')).toBeNull()
})

it('says pitch-shifted playback pauses when the screen locks, on an iPhone or iPad only', async () => {
  vi.mocked(isAppleTouch).mockReturnValue(true)
  await mountPlaying(PHONE)
  await openPractice()
  await tool(PITCH).click()
  await expect
    .element(page.getByRole('dialog', { name: PITCH }).getByText(PITCH_PAUSES_ON_LOCK))
    .toBeVisible()
})

it('closes an open tool panel when the recording becomes unplayable, and leaves it closed after', async () => {
  const { db } = await mountPlaying(WIDE)
  await openPractice()
  const speed = tool(SPEED_LABEL)
  const panel = page.getByRole('dialog', { name: SPEED_LABEL })
  await speed.click()
  await expect.element(panel).toBeVisible()
  const state = (await db.recording_files.get('r1'))?.local_state
  await db.recording_files.update('r1', { local_state: 'capturing' })
  await expect.element(panel).not.toBeInTheDocument()
  await expect.element(speed).toHaveAttribute('aria-expanded', 'false')
  await db.recording_files.update('r1', { local_state: state })
  await expect.poll(() => practice()!.querySelector('[data-player-tools] [inert]')).toBeNull()
  expect(panel.query()).toBeNull()
})
