import { act, renderHook } from '@testing-library/react'
import type { ReactNode } from 'react'
import { expect, it, onTestFinished, vi } from 'vitest'
import { page } from 'vitest/browser'
import { recordingAnalytics } from '../../usage/testing'
import { updateRecording } from '../../commands/recordings'
import type { LocalRecording } from '../../db/types'
import { openTestDb } from '../../test/db'
import { dataProviders, fakePlaybackEngine } from '../../test/providers'
import { renderWithProviders } from '../../test/render'
import { recordingRow } from '../../test/rows'
import { DEFAULT_ISOLATE, isolateFromRow } from '../player/isolate/isolateSetting'
import { PlaybackEngineContext } from '../player/PlaybackEngineProvider'
import { ConfirmProvider } from '../../ui/Confirm'
import { SPEED_NOT_SAVED } from './practiceCopy'
import { usePracticeSettings } from './usePracticeSettings'

vi.mock('../../commands/recordings', { spy: true })

async function mount(overrides: Partial<LocalRecording> = {}) {
  const db = openTestDb()
  const recording = { ...recordingRow('rec-1'), ...overrides }
  await db.recordings.put(recording)
  const analytics = recordingAnalytics()
  const engine = fakePlaybackEngine()
  onTestFinished(() => engine.dispose())
  const data = dataProviders({ db, analytics })
  const hook = renderHook(() => usePracticeSettings({ recording, onError: () => {} }), {
    wrapper: ({ children }: { children: ReactNode }) =>
      data({
        children: (
          <ConfirmProvider>
            <PlaybackEngineContext.Provider value={engine}>
              {children}
            </PlaybackEngineContext.Provider>
          </ConfirmProvider>
        ),
      }),
  })
  return { db, analytics, hook, engine }
}

it('speed_changed bucketed, once the settled speed is written', async () => {
  const { db, analytics, hook } = await mount()
  act(() => hook.result.current.changeSpeed(90))
  act(() => hook.result.current.changeSpeed(80))
  // Leaving writes the value still settling at once.
  hook.unmount()

  await expect
    .poll(() => analytics.sends())
    .toEqual([
      { name: 'speed_changed', props: { speed_bucket: '0.75-0.99', recording_id: 'rec-1' } },
    ])
  expect((await db.recordings.get('rec-1'))?.speed_percent).toBe(80)
})

it('pitch_changed in semitones', async () => {
  const { analytics, hook } = await mount()
  act(() => hook.result.current.changePitch(-250))
  hook.unmount()

  await expect
    .poll(() => analytics.sends())
    .toEqual([{ name: 'pitch_changed', props: { semitones: -2.5, recording_id: 'rec-1' } }])
})

const MUTE_MID = { ...DEFAULT_ISOLATE, effect: 'mute' as const, lowHz: 200, highHz: 4000 }

it('changeIsolate applies to the engine at once and writes once it settles', async () => {
  const { db, engine, hook } = await mount()
  const setIsolate = vi.spyOn(engine, 'setIsolate')
  act(() => hook.result.current.changeIsolate(MUTE_MID))
  expect(setIsolate).toHaveBeenCalledWith(MUTE_MID, false)
  expect(hook.result.current.isolate).toEqual(MUTE_MID)
  expect(isolateFromRow((await db.recordings.get('rec-1'))!)).toEqual(DEFAULT_ISOLATE)

  hook.unmount()
  await expect
    .poll(async () => isolateFromRow((await db.recordings.get('rec-1'))!))
    .toEqual(MUTE_MID)
})

it('applies the engine the mono flag, reading an unknown one as stereo', async () => {
  const mono = await mount({ is_mono: true })
  const monoSet = vi.spyOn(mono.engine, 'setIsolate')
  act(() => mono.hook.result.current.changeIsolate(MUTE_MID))
  expect(monoSet).toHaveBeenCalledWith(MUTE_MID, true)

  const unknown = await mount({ is_mono: null })
  const unknownSet = vi.spyOn(unknown.engine, 'setIsolate')
  act(() => unknown.hook.result.current.changeIsolate(MUTE_MID))
  expect(unknownSet).toHaveBeenCalledWith(MUTE_MID, false)

  // Leaving writes both changes; they land before the databases are deleted.
  mono.hook.unmount()
  unknown.hook.unmount()
  for (const { db } of [mono, unknown]) {
    await expect
      .poll(async () => isolateFromRow((await db.recordings.get('rec-1'))!))
      .toEqual(MUTE_MID)
  }
})

it('isolate_changed carries buckets only, never range values', async () => {
  const { analytics, hook } = await mount()
  act(() => hook.result.current.changeIsolate({ ...DEFAULT_ISOLATE, panStart: -50, panEnd: 0 }))
  act(() => hook.result.current.changeIsolate(MUTE_MID))
  hook.unmount()

  await expect
    .poll(() => analytics.sends())
    .toEqual([
      {
        name: 'isolate_changed',
        props: { effect: 'mute', uses_stereo: false, uses_frequency: true, recording_id: 'rec-1' },
      },
    ])
})

it('isolate_changed reports both buckets true, and both false for an effect change alone', async () => {
  const both = await mount()
  act(() =>
    both.hook.result.current.changeIsolate({
      ...DEFAULT_ISOLATE,
      panStart: -50,
      lowHz: 200,
    }),
  )
  both.hook.unmount()
  await expect
    .poll(() => both.analytics.sends())
    .toEqual([
      {
        name: 'isolate_changed',
        props: { effect: 'solo', uses_stereo: true, uses_frequency: true, recording_id: 'rec-1' },
      },
    ])

  const neither = await mount()
  act(() => neither.hook.result.current.changeIsolate({ ...DEFAULT_ISOLATE, effect: 'mute' }))
  neither.hook.unmount()
  await expect
    .poll(() => neither.analytics.sends())
    .toEqual([
      {
        name: 'isolate_changed',
        props: { effect: 'mute', uses_stereo: false, uses_frequency: false, recording_id: 'rec-1' },
      },
    ])
})

it('isolate_changed reports a stereo range and a full frequency range', async () => {
  const { analytics, hook } = await mount()
  act(() => hook.result.current.changeIsolate({ ...DEFAULT_ISOLATE, panStart: -50, panEnd: 0 }))
  hook.unmount()

  await expect
    .poll(() => analytics.sends())
    .toEqual([
      {
        name: 'isolate_changed',
        props: { effect: 'solo', uses_stereo: true, uses_frequency: false, recording_id: 'rec-1' },
      },
    ])
})

it('isolate_changed reports no stereo range on a mono recording', async () => {
  const { analytics, hook } = await mount({ is_mono: true })
  act(() => hook.result.current.changeIsolate({ ...MUTE_MID, panStart: -50, panEnd: 0 }))
  hook.unmount()

  await expect
    .poll(() => analytics.sends())
    .toEqual([
      {
        name: 'isolate_changed',
        props: { effect: 'mute', uses_stereo: false, uses_frequency: true, recording_id: 'rec-1' },
      },
    ])
})

it('says in an alert that the speed was not saved once practice has closed', async () => {
  const engine = fakePlaybackEngine()
  onTestFinished(() => engine.dispose())
  const Data = dataProviders({ db: openTestDb() })
  let changeSpeed!: (percent: number) => void
  function Practice() {
    ;({ changeSpeed } = usePracticeSettings({
      recording: recordingRow('rec-1'),
      onError: () => {},
    }))
    return null
  }
  const tree = (open: boolean) => (
    <Data>
      <PlaybackEngineContext.Provider value={engine}>
        {open && <Practice />}
      </PlaybackEngineContext.Provider>
    </Data>
  )
  const view = renderWithProviders(tree(true))
  vi.mocked(updateRecording).mockRejectedValueOnce(new Error('Disk full'))
  act(() => changeSpeed(80))
  // Leaving writes the value still settling at once.
  view.rerender(tree(false))
  await expect.element(page.getByRole('alertdialog').getByText(SPEED_NOT_SAVED)).toBeVisible()
})
