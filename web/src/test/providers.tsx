import type { ReactElement, ReactNode } from 'react'
import { onTestFinished, vi } from 'vitest'
import { AnalyticsProvider } from '../usage/AnalyticsProvider'
import type { AnalyticsClient } from '../usage/client'
import { AuthProvider, type AuthSession } from '../auth/AuthContext'
import { DbContext } from '../db/DbProvider'
import type { CrosstuneDb } from '../db/schema'
import { DEFAULT_ISOLATE } from '../features/player/isolate/isolateSetting'
import {
  PlaybackEngine,
  type CreateStage,
  type EngineClock,
  type PlaybackSettings,
} from '../features/player/playbackEngine'
import { FROM_THE_START, type Player } from '../features/player/usePlayer'
import { SyncContext } from '../sync/SyncProvider'
import type { SyncEngine } from '../sync/types'
import { fakeStage } from './fakeStage'
import { fakeEngine, testSession } from './fakeSync'

export { fakeEngine, fakeStage, testSession }

/** Replaces a real `<audio>` element, which can neither decode a fake blob nor build a
 * Web Audio graph from one, so a test drives play state through events instead. Exported so a
 * test that needs `play()` to fail can override it on its own instance. */
export class FakeAudioElement extends EventTarget {
  src = ''
  currentTime = 0
  playbackRate = 1
  preservesPitch = false
  paused = true

  play(): Promise<void> {
    this.paused = false
    this.dispatchEvent(new Event('play'))
    return Promise.resolve()
  }

  pause(): void {
    this.paused = true
    this.dispatchEvent(new Event('pause'))
  }
}

/** A player with nothing loaded whose every call is a spy, to watch what a tree asks of it. */
export function fakePlayer(overrides: Partial<Player> = {}): Player {
  return {
    item: null,
    start: FROM_THE_START,
    play: vi.fn(),
    close: vi.fn(),
    returnFocus: vi.fn(),
    ...overrides,
  }
}

const realClock: EngineClock = {
  every: (ms, fn) => {
    const id = setInterval(fn, ms)
    return () => clearInterval(id)
  },
  after: (ms, fn) => {
    const id = setTimeout(fn, ms)
    return () => clearTimeout(id)
  },
}

/** A recording's settings as it was first added: full speed, no pitch shift, no isolate. */
export const playbackSettings: PlaybackSettings = {
  speedPercent: 100,
  pitchCents: 0,
  isolate: DEFAULT_ISOLATE,
  isMono: false,
}

/** Skips the real isolate and Signalsmith worklets, which need a genuine `HTMLMediaElement`
 * to attach to. */
const noopStage: CreateStage = async () => fakeStage().stage

/**
 * Stands in for the browser's AudioContext until the current test ends, for a test that builds
 * an engine's audio stage but never listens to it. A real AudioContext opens the audio output
 * device, which can stall the page for seconds during a full suite run.
 */
export function fakeAudioContextForTest(): void {
  onTestFinished(() => {
    vi.unstubAllGlobals()
  })
  vi.stubGlobal(
    'AudioContext',
    class {
      state: AudioContextState = 'suspended'
      resume = async () => {
        this.state = 'running'
      }
      suspend = async () => {
        this.state = 'suspended'
      }
      close = async () => {
        this.state = 'closed'
      }
    },
  )
}

/** A playback engine a test can drive and inspect without decoding real audio. Pass an
 * element (a `FakeAudioElement` whose `play` was overridden to reject, say) to control how
 * it behaves, a clock to control its ticks, and a stage (from `fakeStage()`) to watch what
 * it asks of the audio graph. */
export function fakePlaybackEngine(
  element: HTMLAudioElement = new FakeAudioElement() as unknown as HTMLAudioElement,
  clock: EngineClock = realClock,
  createStage: CreateStage = noopStage,
): PlaybackEngine {
  return new PlaybackEngine(element, clock, createStage)
}

export interface ProviderOptions {
  db: CrosstuneDb
  engine?: SyncEngine
  session?: AuthSession
  analytics?: AnalyticsClient
}

/**
 * The data a hook or component reads from context, with no router. Pass it to
 * `renderHook` or `render` as `wrapper`.
 */
export function dataProviders({
  db,
  engine = fakeEngine(),
  session = testSession,
  analytics,
}: ProviderOptions): ({ children }: { children: ReactNode }) => ReactElement {
  return function Providers({ children }) {
    const tree = (
      <AuthProvider value={session}>
        <DbContext.Provider value={db}>
          <SyncContext.Provider value={engine}>{children}</SyncContext.Provider>
        </DbContext.Provider>
      </AuthProvider>
    )
    return analytics ? <AnalyticsProvider client={analytics}>{tree}</AnalyticsProvider> : tree
  }
}
