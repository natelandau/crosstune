import { renderHook } from '@testing-library/react'
import type { ReactNode } from 'react'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import type { CrosstuneDb } from '../../db/schema'
import { openTestDb } from '../../test/db'
import { dataProviders, fakePlaybackEngine, fakePlayer } from '../../test/providers'
import { captureRecording } from '../../test/recordings'
import { updateRecording } from '../../commands/recordings'
import { DEFAULT_ISOLATE, isolateToPatch } from '../player/isolate/isolateSetting'
import { PlaybackEngineContext } from '../player/PlaybackEngineProvider'
import { PlayerContext, type Player } from '../player/usePlayer'
import { PracticeHoldsProvider } from './PracticeHoldsProvider'
import { usePracticeHolds } from './practiceHolds'
import { useTrimHold } from './useTrimHold'

let db: CrosstuneDb

beforeEach(() => {
  db = openTestDb()
})

/** The hook's providers, with the player playing recording `playing` from its page unless
 * `player` says otherwise. */
function setup(
  engine: ReturnType<typeof fakePlaybackEngine>,
  playing: string,
  player: Partial<Player> = {},
) {
  const Data = dataProviders({ db })
  const loaded = fakePlayer({
    item: { kind: 'recording', id: playing },
    appliesSavedSettings: true,
    ...player,
  })
  return ({ children }: { children: ReactNode }) => (
    <Data>
      <PlaybackEngineContext.Provider value={engine}>
        <PlayerContext.Provider value={loaded}>
          <PracticeHoldsProvider>{children}</PracticeHoldsProvider>
        </PlayerContext.Provider>
      </PlaybackEngineContext.Provider>
    </Data>
  )
}

describe('useTrimHold', () => {
  it('plays at 100% and no shift while trimming, then gives back the row settings', async () => {
    const id = await captureRecording(db, { speed_percent: 90, pitch_cents: -200 })
    const engine = fakePlaybackEngine()
    engine.setSpeed(90)
    engine.setPitch(-200)
    const wrapper = setup(engine, id)
    const { result, rerender } = renderHook(
      ({ trimming }: { trimming: boolean }) => {
        useTrimHold(id, trimming)
        return usePracticeHolds()
      },
      { wrapper, initialProps: { trimming: false } },
    )
    rerender({ trimming: true })
    await expect.poll(() => engine.getState().speedPercent).toBe(100)
    expect(engine.getState().pitchCents).toBe(0)
    expect(result.current.held(id)).toEqual({
      speedPercent: 100,
      pitchCents: 0,
      isolate: DEFAULT_ISOLATE,
      trimming: true,
    })

    rerender({ trimming: false })
    await expect.poll(() => engine.getState().speedPercent).toBe(90)
    expect(engine.getState().pitchCents).toBe(-200)
    expect(result.current.held(id)).toBeNull()
  })

  it('plays the default isolate while trimming, then gives back the row setting', async () => {
    const stored = { ...DEFAULT_ISOLATE, effect: 'mute' as const, lowHz: 200, highHz: 4000 }
    const id = await captureRecording(db)
    await updateRecording(db, id, { ...isolateToPatch(stored), is_mono: true })
    const engine = fakePlaybackEngine()
    engine.setIsolate(stored, true)
    expect(engine.getState().isolateEffect).toBe('mute')
    const setIsolate = vi.spyOn(engine, 'setIsolate')
    const { rerender } = renderHook(
      ({ trimming }: { trimming: boolean }) => useTrimHold(id, trimming),
      { wrapper: setup(engine, id), initialProps: { trimming: false } },
    )
    rerender({ trimming: true })
    await expect.poll(() => engine.getState().isolateEffect).toBeNull()
    expect(setIsolate).toHaveBeenLastCalledWith(DEFAULT_ISOLATE, true)

    rerender({ trimming: false })
    await expect.poll(() => engine.getState().isolateEffect).toBe('mute')
    expect(setIsolate).toHaveBeenLastCalledWith(stored, true)
  })

  it.each([
    { playerPlays: 'it from its page', given: { speed: 80, pitch: 300 }, same: true },
    { playerPlays: 'it as recorded', given: { speed: 100, pitch: 0 }, same: true, saved: false },
    { playerPlays: 'another recording', given: { speed: 100, pitch: 0 }, same: false },
    { playerPlays: 'nothing', given: { speed: 100, pitch: 0 }, same: false, idle: true },
  ])(
    'gives back the settings a caller passes only while the player plays $playerPlays',
    async ({ given, same, saved = true, idle = false }) => {
      const id = await captureRecording(db)
      const engine = fakePlaybackEngine()
      const settings = { speed: 80, pitch: 300, isolate: DEFAULT_ISOLATE, isMono: false }
      const player = idle ? { item: null } : { appliesSavedSettings: saved }
      const { rerender } = renderHook(
        ({ trimming }: { trimming: boolean }) => useTrimHold(id, trimming, settings),
        {
          wrapper: setup(engine, same ? id : 'other', player),
          initialProps: { trimming: false },
        },
      )
      rerender({ trimming: true })
      await expect.poll(() => engine.getState().speedPercent).toBe(100)
      expect(engine.getState().pitchCents).toBe(0)
      const setSpeed = vi.spyOn(engine, 'setSpeed')
      const setPitch = vi.spyOn(engine, 'setPitch')
      const setIsolate = vi.spyOn(engine, 'setIsolate')

      rerender({ trimming: false })
      if (given.speed === 100) {
        expect(setSpeed).not.toHaveBeenCalled()
        expect(setPitch).not.toHaveBeenCalled()
        expect(setIsolate).not.toHaveBeenCalled()
      }
      await expect.poll(() => engine.getState().speedPercent).toBe(given.speed)
      expect(engine.getState().pitchCents).toBe(given.pitch)
    },
  )
})
