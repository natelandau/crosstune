import * as Sentry from '@sentry/react'
import { act, renderHook, waitFor } from '@testing-library/react'
import { beforeEach, describe, expect, it, onTestFinished, vi } from 'vitest'
import { recordingAnalytics } from '../../usage/testing'
import { RECORDING_NOT_FOUND, RowGoneError } from '../../commands/messages'
import { updateRecording } from '../../commands/recordings'
import type { CrosstuneDb } from '../../db/schema'
import { openTestDb } from '../../test/db'
import {
  dataProviders,
  FakeAudioElement,
  fakePlaybackEngine,
  playbackSettings,
} from '../../test/providers'
import { captureRecording } from '../../test/recordings'
import type { ConfirmQuestion } from '../../ui/confirmQuestion'
import type { EngineClock } from '../player/playbackEngine'
import type { RecordingView } from '../recordings/useRecordings'
import { TRIM_CONFIRM_TITLE } from './trimViewCopy'
import type { TrackWork } from '../../ui/useWorking'
import { useTrimEditor } from './useTrimEditor'

vi.mock('@sentry/react', { spy: true })
vi.mock('../../commands/recordings', { spy: true })

let db: CrosstuneDb

beforeEach(() => {
  db = openTestDb()
})

const LENGTH_MS = 30_000

/** A clock the test ticks by hand, so the engine reports a position only when told. */
function manualClock() {
  let tick = () => {}
  const clock: EngineClock = {
    every: (_ms, fn) => {
      tick = fn
      return () => {}
    },
    after: () => () => {},
  }
  return { clock, tick: () => tick() }
}

async function setup(confirm: (question: ConfirmQuestion) => Promise<boolean> = async () => true) {
  const id = await captureRecording(db, { durationMs: LENGTH_MS })
  vi.mocked(updateRecording).mockClear()
  const view: RecordingView = {
    recording: (await db.recordings.get(id))!,
    file: await db.recording_files.get(id),
    tuneId: null,
    tuneTitle: null,
    tuneKey: null,
    holdsSplitAudio: false,
  }
  const element = new FakeAudioElement()
  const { clock, tick } = manualClock()
  const engine = fakePlaybackEngine(element as unknown as HTMLAudioElement, clock)
  onTestFinished(() => engine.dispose())
  engine.load(
    'blob:a',
    { fromS: 0, toS: LENGTH_MS / 1000, lengthMs: LENGTH_MS },
    playbackSettings,
    { title: 'Jam' },
  )
  const analytics = recordingAnalytics()
  const onDone = vi.fn()
  const onTrimmedElsewhere = vi.fn()
  let renders = 0
  const rendered = renderHook(
    ({ view }: { view: RecordingView }) => {
      renders++
      return useTrimEditor({
        view,
        engine,
        confirm,
        onDone,
        onTrimmedElsewhere,
        isTop: () => true,
      })
    },
    { wrapper: dataProviders({ db, analytics }), initialProps: { view } },
  )
  return {
    id,
    view,
    element,
    engine,
    tick,
    onDone,
    onTrimmedElsewhere,
    analytics,
    renders: () => renders,
    ...rendered,
  }
}

function press(key: string) {
  document.body.dispatchEvent(new KeyboardEvent('keydown', { key, bubbles: true }))
}

describe('useTrimEditor', () => {
  it("renders on a play, never on the engine's position tick", async () => {
    const { element, engine, tick, result, renders } = await setup()
    act(() => result.current.playSelection())
    expect(result.current.playing).toBe(true)
    const before = renders()
    for (const s of [0.25, 0.5, 1.25]) {
      element.currentTime = s
      act(() => tick())
      expect(engine.getState().positionMs).toBe(s * 1000)
    }
    expect(renders()).toBe(before)
  })

  it('plays the selection and stops at its end', async () => {
    const { element, engine, tick, result } = await setup()
    act(() => result.current.dispatch({ type: 'drag', handle: 'end', ms: 20_000 }))
    act(() => result.current.playSelection())
    expect(engine.getState().playing).toBe(true)
    expect(engine.getState().positionMs).toBe(0)
    element.currentTime = 19.98
    act(() => tick())
    expect(engine.getState().playing).toBe(false)
    expect(engine.getState().positionMs).toBe(20_000)
  })

  it('centers the detail on a handle without moving the playhead', async () => {
    const { engine, result } = await setup()
    act(() => engine.seek(20_000))
    act(() => result.current.showInDetail('end'))
    expect(result.current.trim.focus).toBe('end')
    expect(result.current.changed).toBe(false)
    expect(engine.getState().positionMs).toBe(20_000)
  })

  it('writes nothing when the confirm is declined', async () => {
    const confirm = vi.fn(async () => false)
    const { id, result, onDone } = await setup(confirm)
    act(() => result.current.dispatch({ type: 'drag', handle: 'start', ms: 5000 }))
    await act(() => result.current.save())
    expect(confirm).toHaveBeenCalledWith(
      expect.objectContaining({ title: TRIM_CONFIRM_TITLE(25_000) }),
    )
    expect(vi.mocked(updateRecording)).not.toHaveBeenCalled()
    expect(onDone).not.toHaveBeenCalled()
    expect((await db.recordings.get(id))!.trim_start_ms).toBe(0)
  })

  it('calls onTrimmedElsewhere when a trim lands from elsewhere while open', async () => {
    const { view, rerender, onTrimmedElsewhere } = await setup()
    expect(onTrimmedElsewhere).not.toHaveBeenCalled()
    rerender({ view: { ...view, recording: { ...view.recording, trim_start_ms: 3000 } } })
    await waitFor(() => expect(onTrimmedElsewhere).toHaveBeenCalledTimes(1))
  })

  /** A confirm that never answers, holding the signal it was asked with. */
  function pendingConfirm() {
    const asked: { signal?: AbortSignal } = {}
    const confirm = (question: ConfirmQuestion) => {
      asked.signal = question.signal
      return new Promise<boolean>(() => {})
    }
    return { asked, confirm }
  }

  it('withdraws an open Save question when a trim lands from elsewhere', async () => {
    const { asked, confirm } = pendingConfirm()
    const { view, result, rerender } = await setup(confirm)
    act(() => result.current.dispatch({ type: 'drag', handle: 'start', ms: 5000 }))
    act(() => void result.current.save())
    await expect.poll(() => asked.signal).toBeDefined()
    expect(asked.signal!.aborted).toBe(false)
    rerender({ view: { ...view, recording: { ...view.recording, trim_start_ms: 3000 } } })
    await expect.poll(() => asked.signal!.aborted).toBe(true)
    expect(vi.mocked(updateRecording)).not.toHaveBeenCalled()
  })

  it('withdraws an open Save question when the editor goes', async () => {
    const { asked, confirm } = pendingConfirm()
    const { result, unmount } = await setup(confirm)
    act(() => result.current.dispatch({ type: 'drag', handle: 'start', ms: 5000 }))
    act(() => void result.current.save())
    await expect.poll(() => asked.signal).toBeDefined()
    unmount()
    await expect.poll(() => asked.signal!.aborted).toBe(true)
    expect(vi.mocked(updateRecording)).not.toHaveBeenCalled()
  })

  it('Space plays the selection, and pauses it again', async () => {
    const { engine } = await setup()
    act(() => press(' '))
    expect(engine.getState().playing).toBe(true)
    act(() => press(' '))
    expect(engine.getState().playing).toBe(false)
  })

  it('hands only the write to the tracker, once the question is answered', async () => {
    let answer!: (ok: boolean) => void
    const { result } = await setup(() => new Promise<boolean>((resolve) => (answer = resolve)))
    act(() => result.current.dispatch({ type: 'drag', handle: 'start', ms: 5000 }))
    let tracked = 0
    const track: TrackWork = (work) => {
      tracked += 1
      return work
    }
    let saved!: Promise<void>
    act(() => {
      saved = result.current.save(track)
    })
    await waitFor(() => expect(answer).toBeDefined())
    expect(tracked).toBe(0)
    answer(true)
    await act(() => saved)
    expect(tracked).toBe(1)
    expect(vi.mocked(updateRecording)).toHaveBeenCalledTimes(1)
  })

  it('sends recording_trimmed once the trim is written', async () => {
    const { id, result, onDone, analytics } = await setup()
    act(() => result.current.dispatch({ type: 'drag', handle: 'start', ms: 5000 }))
    await act(() => result.current.save())

    await waitFor(() => expect(onDone).toHaveBeenCalledTimes(1))
    expect(analytics.sends()).toEqual([{ name: 'recording_trimmed', props: { recording_id: id } }])
  })

  it('sends nothing when the trim is declined or the write fails', async () => {
    const declined = await setup(async () => false)
    act(() => declined.result.current.dispatch({ type: 'drag', handle: 'start', ms: 5000 }))
    await act(() => declined.result.current.save())
    expect(vi.mocked(updateRecording)).not.toHaveBeenCalled()
    expect(declined.analytics.sends()).toEqual([])

    const failing = await setup()
    vi.mocked(updateRecording).mockRejectedValueOnce(new Error('nope'))
    act(() => failing.result.current.dispatch({ type: 'drag', handle: 'start', ms: 5000 }))
    await act(() => failing.result.current.save())
    await waitFor(() => expect(failing.result.current.error).not.toBeNull())
    expect(failing.analytics.sends()).toEqual([])
  })

  it.each([
    { name: 'records a failed save', cause: new Error('Disk full'), recorded: true },
    {
      name: 'records nothing when the recording is gone',
      cause: new RowGoneError(RECORDING_NOT_FOUND),
      recorded: false,
    },
  ])('$name', async ({ cause, recorded }) => {
    const capture = vi.mocked(Sentry.captureException).mockReturnValue('')
    const { result } = await setup()
    vi.mocked(updateRecording).mockRejectedValueOnce(cause)
    act(() => result.current.dispatch({ type: 'drag', handle: 'start', ms: 5000 }))
    await act(() => result.current.save())
    await waitFor(() => expect(result.current.saving).toBe(false))
    expect(capture.mock.calls).toEqual(recorded ? [[cause]] : [])
  })
})
