import { expect, it, vi } from 'vitest'
import { page, userEvent } from 'vitest/browser'
import type * as recordings from '../../commands/recordings'
import { updateRecording } from '../../commands/recordings'
import type { CrosstuneDb } from '../../db/schema'
import type { PlaybackEngine } from '../player/playbackEngine'
import {
  PLAY_SELECTION,
  SAVE_TRIM,
  TRIM_CHANGED_ELSEWHERE,
  TRIM_CONFIRM_ACTION,
  TRIM_CONFIRM_TITLE,
  TRIM_NOT_SAVED,
} from './trimViewCopy'
import { GO_TO_END, GO_TO_START } from '../../ui/player/Transport'
import { TRIM } from './trimCopy'
import { SAVE_SPLIT, SPLIT } from './splitCopy'
import { START_HANDLE } from './TrimStrip'
import { NUDGE_LARGE_MS } from './panel'
import { CANCEL } from '../../ui/confirmCopy'
import { MORE_ACTIONS } from '../../ui/menuCopy'
import { PAUSE, PLAY } from '../player/transportCopy'
import { TAB_BAR } from '../../layout/tabs'
import { LOOPS_LABEL } from '../../ui/player/playerToolCopy'
import { FIT, ZOOM_IN, ZOOM_OUT } from '../../ui/player/ZoomControl'
import { drag } from '../../test/gestures'
import { recordingFile, recordingRow } from '../../test/rows'
import { renderHookWithProviders } from '../../test/render'
import { useOverlayClaim } from '../../ui/overlayClaim'
import {
  mountPlaying,
  openPractice,
  PHONE,
  player,
  practice,
  recordingPage,
  press,
  WIDE,
} from '../../test/practice'

vi.mock('../../commands/recordings', { spy: true })

const practiceDialog = () => recordingPage()
const trimDialog = () => page.getByRole('dialog', { name: TRIM })
const more = () => practiceDialog().getByRole('button', { name: MORE_ACTIONS })
const startHandle = () => trimDialog().getByRole('slider', { name: START_HANDLE })

/** Practice opened on the recording, then Trim chosen from More, once the audio's length is set. */
async function openTrim(engine: PlaybackEngine) {
  await openPractice()
  await more().click()
  await page.getByRole('menuitem', { name: TRIM }).click()
  await expect.element(startHandle()).toBeVisible()
  await expect.poll(() => engine.getState().lengthMs).toBeGreaterThan(0)
}

/** The start handle moved from where it is to `ms`, a whole number of seconds, with Page Up. */
async function setStartAt(ms: number) {
  const handle = startHandle()
  const from = Number(handle.element().getAttribute('aria-valuenow'))
  ;(handle.element() as HTMLElement).focus()
  for (let at = from; at < ms; at += NUDGE_LARGE_MS) await userEvent.keyboard('{PageUp}')
  await expect.element(handle).toHaveAttribute('aria-valuenow', String(ms))
}

/** Back in practice with focus on More, which opened trim. */
async function expectBackOnMore() {
  await expect.element(more()).toBeVisible()
  await expect.element(page.getByRole('slider', { name: START_HANDLE })).not.toBeInTheDocument()
  await expect.poll(() => document.activeElement).toBe(more().element())
}

const trimStart = async (db: CrosstuneDb) => (await db.recordings.get('r1'))?.trim_start_ms

it('opens from More in place of practice, with a grip on each handle', async () => {
  const { engine } = await mountPlaying(WIDE)
  await openTrim(engine)
  expect(practice()).not.toBeNull()
  const lines = [...practice()!.querySelectorAll<HTMLElement>('[data-handle] > span:first-child')]
  expect(lines.length).toBeGreaterThan(0)
  await expect
    .poll(() => practice()!.querySelectorAll('[data-handle] [data-grip]').length)
    .toBe(lines.length)
  await expect
    .poll(() => document.activeElement)
    .toBe(trimDialog().getByRole('button', { name: CANCEL }).element())
})

/** The recording page of another recording, so the bar for the one playing shows beside it. */
async function openOtherRecording(frame: typeof PHONE) {
  const { db, router } = await mountPlaying(frame)
  await db.recordings.put(recordingRow('r2', { tune_id: 't1', label: 'Other recording' }))
  await db.recording_files.put(
    recordingFile('r2', {
      blob: new Blob(['x'], { type: 'audio/mp4' }),
      local_duration_ms: 60_000,
    }),
  )
  await router.navigate('/catalog/t1/recordings/r2')
  await expect.element(player()).toBeVisible()
}

/** `title` chosen from More, once its Cancel shows. */
async function openEditor(title: string) {
  await more().click()
  await page.getByRole('menuitem', { name: title }).click()
  const dialog = page.getByRole('dialog', { name: title })
  await expect.element(dialog.getByRole('button', { name: CANCEL })).toBeVisible()
  return dialog
}

it.each([
  { title: TRIM, save: SAVE_TRIM, frame: PHONE, frameName: 'phone' },
  { title: SPLIT, save: SAVE_SPLIT, frame: PHONE, frameName: 'phone' },
  { title: TRIM, save: SAVE_TRIM, frame: WIDE, frameName: 'wide' },
  { title: SPLIT, save: SAVE_SPLIT, frame: WIDE, frameName: 'wide' },
])(
  '$title on a $frameName frame shows Cancel, $title, and Save, and hides the tools and the now-playing bar until Cancel',
  async ({ title, save, frame }) => {
    await openOtherRecording(frame)
    const dialog = await openEditor(title)
    await expect.element(dialog.getByRole('heading', { name: title })).toBeVisible()
    await expect.element(dialog.getByRole('button', { name: save })).toBeVisible()
    await expect
      .element(page.getByRole('button', { name: new RegExp(`^${LOOPS_LABEL}`) }))
      .not.toBeInTheDocument()
    await expect.element(player()).not.toBeInTheDocument()

    await dialog.getByRole('button', { name: CANCEL }).click()
    await expect.element(player()).toBeVisible()
  },
)

it.each([TRIM, SPLIT])('%s on the phone hides the tab bar until Cancel', async (title) => {
  await openOtherRecording(PHONE)
  const tabBar = page.getByRole('navigation', { name: TAB_BAR })
  await expect.element(tabBar).toBeVisible()
  const dialog = await openEditor(title)
  await expect.element(tabBar).not.toBeInTheDocument()

  await dialog.getByRole('button', { name: CANCEL }).click()
  await expect.element(tabBar).toBeVisible()
})

it("a press low on the detail's end handle at the recording's end reaches the handle", async () => {
  const { engine } = await mountPlaying(WIDE)
  await openTrim(engine)
  const handle = () =>
    practice()!.querySelector<HTMLElement>('[data-trim-detail] [data-handle="end"]')!
  // Trim opens on the start handle; Go to End brings the end, still at the recording's end, in.
  await trimDialog().getByRole('button', { name: GO_TO_END }).click()
  await expect.poll(() => handle()?.getBoundingClientRect().width ?? 0).toBeGreaterThan(0)
  const rect = handle().getBoundingClientRect()
  const hit = document.elementFromPoint(rect.left + rect.width / 2, rect.bottom - 2)
  expect(handle().contains(hit)).toBe(true)
})

it.each([TRIM, SPLIT])('Fit in %s zooms out to the whole recording', async (title) => {
  await mountPlaying(WIDE)
  await openPractice()
  const dialog = await openEditor(title)
  const zoomOut = dialog.getByRole('button', { name: ZOOM_OUT })
  await dialog.getByRole('button', { name: ZOOM_IN }).click()
  await expect.element(zoomOut).toBeEnabled()
  await dialog.getByRole('button', { name: FIT }).click()
  await expect.element(zoomOut).toBeDisabled()
})

it("Trim's transport uses the shared transport", async () => {
  const { engine } = await mountPlaying(WIDE)
  await openTrim(engine)
  const transport = practice()!.querySelector('[data-player-transport]')
  expect(
    [...(transport?.querySelectorAll('button') ?? [])].map((button) =>
      button.getAttribute('aria-label'),
    ),
  ).toEqual([GO_TO_START, expect.toBeOneOf([PLAY_SELECTION, PAUSE]), GO_TO_END])
})

it('tints the kept range from the start handle to the end handle', async () => {
  const { engine } = await mountPlaying(WIDE)
  await openTrim(engine)
  const overview = () => practice()!.querySelector<HTMLElement>('[data-range-span]')!
  await expect.poll(() => overview().style.left).toBe('0%')
  await expect.poll(() => overview().style.width).toBe('100%')
  await setStartAt(5000)
  await expect
    .poll(() => parseFloat(overview().style.left))
    .toBeCloseTo((5000 / engine.getState().lengthMs) * 100, 3)
})

it('saves after confirming, then returns to practice with focus on More', async () => {
  const { db, engine } = await mountPlaying(WIDE)
  await openTrim(engine)
  await setStartAt(5000)
  await trimDialog().getByRole('button', { name: SAVE_TRIM }).click()
  const question = page.getByRole('alertdialog', { name: TRIM_CONFIRM_TITLE(55_000) })
  await question.getByRole('button', { name: TRIM_CONFIRM_ACTION }).click()

  await expect.poll(() => trimStart(db)).toBe(5000)
  await expectBackOnMore()
})

it('discards the edit on Cancel', async () => {
  const { db, engine } = await mountPlaying(WIDE)
  await openTrim(engine)
  await setStartAt(5000)
  await trimDialog().getByRole('button', { name: CANCEL }).click()

  await expectBackOnMore()
  expect(await trimStart(db)).toBe(0)
  expect(await db.outbox.where({ table: 'recordings', row_id: 'r1' }).count()).toBe(0)
})

it('steps back out to practice with Escape', async () => {
  const { engine } = await mountPlaying(WIDE)
  await openTrim(engine)
  press('Escape')
  await expectBackOnMore()
  expect(practice()).not.toBeNull()
})

it('gives way to a trim written elsewhere, and says so', async () => {
  const { db, engine } = await mountPlaying(WIDE)
  await openTrim(engine)
  await db.recordings.update('r1', { trim_start_ms: 3000 })
  await expectBackOnMore()
  await expect.element(practiceDialog().getByText(TRIM_CHANGED_ELSEWHERE)).toBeVisible()
})

it("plays at 100% while trimming and at the recording's own speed after", async () => {
  const { engine } = await mountPlaying(WIDE, { recording: { speed_percent: 90 } })
  await openPractice()
  // Played again from the page, so the recording's own speed applies.
  await practiceDialog().getByRole('button', { name: PAUSE, exact: true }).click()
  await practiceDialog().getByRole('button', { name: PLAY, exact: true }).click()
  await expect.poll(() => engine.getState().speedPercent).toBe(90)
  await more().click()
  await page.getByRole('menuitem', { name: TRIM }).click()
  await expect.element(startHandle()).toBeVisible()
  await expect.poll(() => engine.getState().speedPercent).toBe(100)

  await trimDialog().getByRole('button', { name: CANCEL }).click()
  await expect.element(more()).toBeVisible()
  await expect.poll(() => engine.getState().speedPercent).toBe(90)
})

it('holds Cancel and Escape while the confirmed trim is written', async () => {
  const actual = await vi.importActual<typeof recordings>('../../commands/recordings')
  let release = () => {}
  const held = new Promise<void>((resolve) => (release = resolve))
  vi.mocked(updateRecording).mockImplementationOnce(async (...args) => {
    await held
    return actual.updateRecording(...args)
  })
  const { db, engine } = await mountPlaying(WIDE)
  await openTrim(engine)
  await setStartAt(5000)
  await trimDialog().getByRole('button', { name: SAVE_TRIM }).click()
  const question = page.getByRole('alertdialog', { name: TRIM_CONFIRM_TITLE(55_000) })
  await question.getByRole('button', { name: TRIM_CONFIRM_ACTION }).click()

  const cancel = trimDialog().getByRole('button', { name: CANCEL })
  await expect.element(cancel).toBeDisabled()
  await expect.poll(() => vi.mocked(updateRecording).mock.calls.length).toBe(1)
  // Trim takes keys again only once the question has gone.
  await expect.element(question).not.toBeInTheDocument()
  press('Escape')
  // A key pressed after Escape is handled after it, so the start handle still taking Page Up
  // proves Escape left trim open.
  ;(startHandle().element() as HTMLElement).focus()
  await userEvent.keyboard('{PageUp}')
  await expect.element(startHandle()).toHaveAttribute('aria-valuenow', '6000')
  await expect.element(trimDialog()).toBeVisible()

  release()
  await expect.poll(() => trimStart(db)).toBe(5000)
  await expectBackOnMore()
})

it('says a failed save', async () => {
  vi.mocked(updateRecording).mockRejectedValueOnce(new Error('offline'))
  const { engine } = await mountPlaying(WIDE)
  await openTrim(engine)
  await setStartAt(5000)
  await trimDialog().getByRole('button', { name: SAVE_TRIM }).click()
  const question = page.getByRole('alertdialog', { name: TRIM_CONFIRM_TITLE(55_000) })
  await question.getByRole('button', { name: TRIM_CONFIRM_ACTION }).click()

  await expect.element(trimDialog().getByRole('alert')).toHaveTextContent(TRIM_NOT_SAVED)
})

it('trims on the phone, where a drag on its header leaves practice open', async () => {
  const { engine } = await mountPlaying(PHONE)
  await openTrim(engine)
  const dialog = trimDialog()
  await expect.element(dialog.getByRole('button', { name: CANCEL })).toBeVisible()
  await expect.element(dialog.getByRole('button', { name: SAVE_TRIM })).toBeVisible()

  await drag(page.elementLocator(practice()!.querySelector('[data-editor-header]')!), 0, 600)
  await expect.element(startHandle()).toBeVisible()
  expect(practice()).not.toBeNull()
  await expect.poll(() => practice()!.getBoundingClientRect().top).toBe(0)
})

it('returns focus to More once, so a later overlay on practice leaves focus alone', async () => {
  const { db, engine } = await mountPlaying(WIDE)
  await openTrim(engine)
  await setStartAt(5000)
  await trimDialog().getByRole('button', { name: SAVE_TRIM }).click()
  const question = page.getByRole('alertdialog', { name: TRIM_CONFIRM_TITLE(55_000) })
  await question.getByRole('button', { name: TRIM_CONFIRM_ACTION }).click()
  await expect.poll(() => trimStart(db)).toBe(5000)
  await expectBackOnMore()

  const other = practice()!.querySelector<HTMLElement>('[data-player-transport] button')!
  other.focus()
  await expect.poll(() => document.activeElement).toBe(other)
  // Mounting and unmounting run in act, so the page has seen the claim come and go by the time
  // each returns.
  const stacked = renderHookWithProviders(() => useOverlayClaim({ close: () => {} }))
  stacked.unmount()
  expect(document.activeElement).toBe(other)
})
