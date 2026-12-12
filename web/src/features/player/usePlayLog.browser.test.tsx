import { render } from '@testing-library/react'
import { useCallback, useEffect, useState, type ReactNode } from 'react'
import { describe, expect, it, onTestFinished } from 'vitest'
import { AnalyticsProvider } from '../../usage/AnalyticsProvider'
import type { AnalyticsClient } from '../../usage/client'
import { recordingAnalytics } from '../../usage/testing'
import { DbContext } from '../../db/DbProvider'
import type { CrosstuneDb } from '../../db/schema'
import { openTestDb } from '../../test/db'
import { fakePlaybackEngine, FakeAudioElement, playbackSettings } from '../../test/providers'
import { linkRow, recordingRow } from '../../test/rows'
import { usePracticeLog } from '../practice/usePracticeLog'
import type { HeldSettings } from '../practice/practiceHolds'
import { PlaybackEngineContext } from './PlaybackEngineProvider'
import type { EngineClock, PlaybackEngine } from './playbackEngine'
import type { PlayOrigin, PlayTransition } from './playLog'
import { PlayLogContext, usePlayLog, type PlayerPlayLog } from './usePlayLog'
import type { PlayerItem } from '../../domain/playerItem'

// The engine's own ticks only move the reported position, which no log reads.
const stillClock: EngineClock = { every: () => () => {}, after: () => () => {} }
const SPAN = { fromS: 0, toS: 60, lengthMs: 60_000 }
const REC: PlayerItem = { kind: 'recording', id: 'rec-1' }

function setup() {
  const db = openTestDb()
  const element = new FakeAudioElement()
  const engine = fakePlaybackEngine(element as unknown as HTMLAudioElement, stillClock)
  onTestFinished(() => engine.dispose())
  let t = Date.parse('2026-03-01T12:00:00.000Z')
  const now = () => t
  const advance = (ms: number) => {
    t += ms
  }
  return { db, element, engine, now, advance }
}

/** Puts the page behind another tab or app, as the browser reports it. */
function hidePage() {
  Object.defineProperty(document, 'visibilityState', { configurable: true, get: () => 'hidden' })
  onTestFinished(showPage)
  document.dispatchEvent(new Event('visibilitychange'))
}

function showPage() {
  // The own property shadows the document's real getter; deleting it restores that.
  delete (document as { visibilityState?: unknown }).visibilityState
  document.dispatchEvent(new Event('visibilitychange'))
}

/** Every play's context and length, and the number of practice sessions, read together. */
async function written(db: CrosstuneDb) {
  const plays = await db.play_events.orderBy('id').toArray()
  return {
    plays: plays.map((p) => [p.context, p.listened_ms]),
    practice: await db.practice_sessions.count(),
  }
}

/** Practice's hold, as its provider keeps it, for a test to set. */
function fakeOverlay() {
  const holds = new Map<string, HeldSettings>()
  const listeners = new Set<() => void>()
  return {
    held: (id: string) => holds.get(id) ?? null,
    hold: (id: string, settings: HeldSettings | null) => {
      if (settings) holds.set(id, settings)
      else holds.delete(id)
      for (const listener of listeners) listener()
    },
    subscribe: (listener: () => void) => {
      listeners.add(listener)
      return () => {
        listeners.delete(listener)
      }
    },
  }
}

function Practice({
  id,
  overlay,
  now,
}: {
  id: string | null
  overlay: ReturnType<typeof fakeOverlay>
  now: () => number
}) {
  usePracticeLog(id, overlay, { now })
  return null
}

interface HarnessProps {
  item: PlayerItem | null
  origin?: PlayOrigin
  transition?: PlayTransition
  overlayId?: string | null
  linkStopped?: boolean
}

function harness(
  db: CrosstuneDb,
  engine: PlaybackEngine,
  now: () => number,
  initial: HarnessProps,
  analytics?: AnalyticsClient,
) {
  const overlay = fakeOverlay()
  const latest: { current: PlayerPlayLog | null } = { current: null }
  function Harness({
    item,
    origin = { context: 'row' },
    transition,
    overlayId = null,
    linkStopped,
  }: HarnessProps) {
    const control = usePlayLog(engine, item, origin, { transition, now, linkStopped })
    useEffect(() => {
      latest.current = control
    })
    return (
      <PlayLogContext.Provider value={control}>
        <Practice id={overlayId} overlay={overlay} now={now} />
      </PlayLogContext.Provider>
    )
  }
  const tree = (props: HarnessProps) => {
    const inner = (
      <DbContext.Provider value={db}>
        <PlaybackEngineContext.Provider value={engine}>
          <Harness {...props} />
        </PlaybackEngineContext.Provider>
      </DbContext.Provider>
    )
    return analytics ? <AnalyticsProvider client={analytics}>{inner}</AnalyticsProvider> : inner
  }
  const view = render(tree(initial))
  return {
    overlay,
    rerender: (props: HarnessProps) => view.rerender(tree(props)),
    control: () => latest.current!,
  }
}

const META = { title: 'Reel' }

function loadAndPlay(engine: PlaybackEngine) {
  engine.load('blob:rec-1', SPAN, playbackSettings, META)
  engine.play()
}

describe('usePlayLog', () => {
  it('a played recording lands in play_events', async () => {
    const { db, engine, now, advance } = setup()
    await db.recordings.put(recordingRow('rec-1', { tune_id: 'tune-1' }))
    const { rerender } = harness(db, engine, now, {
      item: REC,
      origin: { context: 'list', listId: 'list-1' },
    })
    loadAndPlay(engine)
    advance(12_000)
    engine.pause()
    rerender({ item: null })

    await expect
      .poll(() => db.play_events.toArray())
      .toEqual([
        expect.objectContaining({
          recording_id: 'rec-1',
          tune_id: 'tune-1',
          link_id: null,
          context: 'list',
          list_id: 'list-1',
          started_at: '2026-03-01T12:00:00.000Z',
          listened_ms: 12_000,
        }),
      ])
    await expect.poll(() => db.outbox.count()).toBe(1)
  })

  it('flushes an open play on page hide', async () => {
    const { db, engine, now, advance } = setup()
    await db.recordings.put(recordingRow('rec-1'))
    harness(db, engine, now, { item: REC })
    loadAndPlay(engine)
    advance(15_000)
    window.dispatchEvent(new PageTransitionEvent('pagehide'))

    await expect
      .poll(() => db.play_events.toArray())
      .toEqual([
        expect.objectContaining({ recording_id: 'rec-1', context: 'row', listened_ms: 15_000 }),
      ])
  })

  it('a recording played to its end and replayed is two plays', async () => {
    const { db, element, engine, now, advance } = setup()
    await db.recordings.put(recordingRow('rec-1'))
    const { rerender } = harness(db, engine, now, { item: REC })
    loadAndPlay(engine)
    advance(60_000)
    element.paused = true
    element.dispatchEvent(new Event('ended'))
    engine.play()
    advance(12_000)
    engine.pause()
    rerender({ item: null })

    await expect
      .poll(() => written(db))
      .toEqual({
        plays: [
          ['row', 60_000],
          ['row', 12_000],
        ],
        practice: 0,
      })
  })

  it("a new recording's play never takes the outgoing recording's length", async () => {
    const { db, engine, now, advance } = setup()
    await db.recordings.bulkPut([
      recordingRow('rec-1'),
      recordingRow('rec-2'),
      recordingRow('rec-3'),
    ])
    const { rerender } = harness(db, engine, now, { item: REC })
    engine.load('blob:rec-1', { fromS: 0, toS: 4, lengthMs: 4_000 }, playbackSettings, META)
    engine.play()
    advance(1_000)
    rerender({ item: { kind: 'recording', id: 'rec-2' } })
    // Still loaded, the outgoing recording reports its 4 s length once more.
    engine.pause()
    engine.unload()
    // A length the engine learns only from the media, which this one never reports.
    engine.load('blob:rec-2', { fromS: 0, toS: Infinity, lengthMs: 0 }, playbackSettings, META)
    engine.play()
    advance(5_000)
    engine.pause()
    // Under the full ten seconds an unknown length needs; 4 s would have let it through.
    rerender({ item: { kind: 'recording', id: 'rec-3' } })
    engine.unload()
    engine.load('blob:rec-3', SPAN, playbackSettings, META)
    engine.play()
    advance(12_000)
    engine.pause()
    rerender({ item: null })

    await expect
      .poll(async () =>
        (await db.play_events.orderBy('id').toArray()).map((p) => [p.recording_id, p.listened_ms]),
      )
      .toEqual([['rec-3', 12_000]])
  })

  it('a short recording heard whole above normal speed is a play', async () => {
    const { db, engine, now, advance } = setup()
    await db.recordings.put(recordingRow('rec-1'))
    const { rerender } = harness(db, engine, now, { item: REC })
    engine.load(
      'blob:rec-1',
      { fromS: 0, toS: 6, lengthMs: 6_000 },
      { ...playbackSettings, speedPercent: 150 },
      META,
    )
    engine.play()
    advance(4_000)
    engine.pause()
    rerender({ item: null })

    await expect.poll(() => written(db)).toEqual({ plays: [['row', 4_000]], practice: 0 })
  })

  it('a tab hidden while playing keeps one play', async () => {
    const { db, engine, now, advance } = setup()
    await db.recordings.put(recordingRow('rec-1'))
    const { rerender } = harness(db, engine, now, { item: REC })
    loadAndPlay(engine)
    advance(8_000)
    hidePage()
    advance(8_000)
    showPage()
    advance(8_000)
    engine.pause()
    rerender({ item: null })

    await expect.poll(() => written(db)).toEqual({ plays: [['row', 24_000]], practice: 0 })
  })

  it('a tab hidden while paused flushes the play', async () => {
    const { db, engine, now, advance } = setup()
    await db.recordings.put(recordingRow('rec-1'))
    harness(db, engine, now, { item: REC })
    loadAndPlay(engine)
    advance(12_000)
    engine.pause()
    hidePage()

    await expect.poll(() => written(db)).toEqual({ plays: [['row', 12_000]], practice: 0 })
  })

  it('a practice visit that plays a loop is practice, not a play', async () => {
    const { db, engine, now, advance } = setup()
    await db.recordings.put(recordingRow('rec-1', { tune_id: 'tune-1' }))
    const { rerender } = harness(db, engine, now, { item: REC })
    loadAndPlay(engine)
    advance(4_000)
    rerender({ item: REC, overlayId: 'rec-1' })
    engine.setLoop({ id: 'loop-1', label: 'B part', fromS: 10, toS: 20 })
    engine.setRepeat(true)
    advance(14_000)
    rerender({ item: REC, overlayId: null })
    engine.pause()
    // A dock play after the visit, so a wrong play from the visit would be written before it.
    engine.play()
    advance(11_000)
    engine.pause()
    rerender({ item: null })

    await expect.poll(() => written(db)).toEqual({ plays: [['dock', 11_000]], practice: 1 })
    await expect
      .poll(() => db.practice_sessions.toArray())
      .toEqual([
        expect.objectContaining({
          recording_id: 'rec-1',
          tune_id: 'tune-1',
          duration_ms: 14_000,
          loop_ids: ['loop-1'],
          speed_percent: 100,
          pitch_cents: 0,
        }),
      ])
  })

  it('a practice visit at the default settings is a play from practice', async () => {
    const { db, engine, now, advance } = setup()
    await db.recordings.put(recordingRow('rec-1'))
    const { rerender } = harness(db, engine, now, { item: REC, overlayId: 'rec-1' })
    loadAndPlay(engine)
    advance(20_000)
    engine.pause()
    rerender({ item: REC, overlayId: null })

    await expect
      .poll(() => written(db))
      .toEqual({ plays: [['recording_screen', 20_000]], practice: 0 })
  })

  it('a tab hidden while practice plays keeps one visit', async () => {
    const { db, engine, now, advance } = setup()
    await db.recordings.put(recordingRow('rec-1'))
    const { rerender } = harness(db, engine, now, { item: REC, overlayId: 'rec-1' })
    loadAndPlay(engine)
    advance(8_000)
    hidePage()
    advance(8_000)
    showPage()
    engine.pause()
    rerender({ item: REC, overlayId: null })

    await expect
      .poll(() => written(db))
      .toEqual({ plays: [['recording_screen', 16_000]], practice: 0 })
  })

  it('a tab hidden while practice is paused ends the visit', async () => {
    const { db, engine, now, advance } = setup()
    await db.recordings.put(recordingRow('rec-1'))
    harness(db, engine, now, { item: REC, overlayId: 'rec-1' })
    loadAndPlay(engine)
    advance(12_000)
    engine.pause()
    hidePage()

    await expect
      .poll(() => written(db))
      .toEqual({ plays: [['recording_screen', 12_000]], practice: 0 })
  })

  it('practice opened as its recording loads leaves the play before it whole', async () => {
    const { db, engine, now, advance } = setup()
    await db.recordings.bulkPut([recordingRow('rec-1'), recordingRow('rec-2')])
    const { rerender } = harness(db, engine, now, { item: REC })
    loadAndPlay(engine)
    advance(14_000)
    // Practice for rec-2 opens only once Play on it loads it, in the same render.
    rerender({ item: { kind: 'recording', id: 'rec-2' }, overlayId: 'rec-2' })
    engine.load('blob:rec-2', SPAN, playbackSettings, META)
    engine.play()
    advance(20_000)
    engine.pause()
    rerender({ item: { kind: 'recording', id: 'rec-2' }, overlayId: null })
    rerender({ item: null })

    await expect
      .poll(() => written(db))
      .toEqual({
        plays: [
          ['row', 14_000],
          ['recording_screen', 20_000],
        ],
        practice: 0,
      })
  })

  it('time in the trim view at the default settings counts toward no play', async () => {
    const { db, engine, now, advance } = setup()
    await db.recordings.put(recordingRow('rec-1'))
    const { overlay, rerender } = harness(db, engine, now, { item: REC, overlayId: 'rec-1' })
    loadAndPlay(engine)
    advance(4_000)
    overlay.hold('rec-1', { ...playbackSettings, trimming: true })
    advance(20_000)
    overlay.hold('rec-1', null)
    engine.pause()
    rerender({ item: REC, overlayId: null })
    // Playing on in the dock afterward is a play of its own, written after the visit's outcome.
    engine.play()
    advance(11_000)
    engine.pause()
    rerender({ item: null })

    await expect.poll(() => written(db)).toEqual({ plays: [['dock', 11_000]], practice: 0 })
  })
})

/** Fakes the browser's media session, so a test can press its lock-screen controls. */
function fakeMediaSession() {
  const handlers = new Map<MediaSessionAction, MediaSessionActionHandler>()
  const session = {
    metadata: null,
    setActionHandler: (action: MediaSessionAction, handler: MediaSessionActionHandler | null) => {
      if (handler) handlers.set(action, handler)
      else handlers.delete(action)
    },
    setPositionState: () => {},
  } as unknown as MediaSession
  Object.defineProperty(navigator, 'mediaSession', { value: session, configurable: true })
  // The own property shadows the browser's; deleting it restores that.
  onTestFinished(() => void Reflect.deleteProperty(navigator, 'mediaSession'))
  return (action: MediaSessionAction) => handlers.get(action)?.({ action })
}

/** Each play's item and play history fields, in the order written. */
async function history(db: CrosstuneDb) {
  const plays = await db.play_events.orderBy('started_at').toArray()
  return plays.map((p) => ({
    item: p.recording_id ?? p.link_id,
    context: p.context,
    tune_id: p.tune_id,
    listened_ms: p.listened_ms,
    timed: p.timed,
    skipped: p.skipped,
    repeated: p.repeated,
    opened_externally: p.opened_externally,
    service: p.service,
  }))
}

describe('usePlayLog play history', () => {
  const LIST: PlayOrigin = { context: 'list', listId: 'list-1' }

  it('a repeat-one replay is written as repeated', async () => {
    const { db, element, engine, now, advance } = setup()
    await db.recordings.put(recordingRow('rec-1'))
    const { rerender, control } = harness(db, engine, now, { item: REC, origin: LIST })
    loadAndPlay(engine)
    advance(60_000)
    element.paused = true
    element.dispatchEvent(new Event('ended'))
    control().replay(LIST, { restartsPrevious: true })
    engine.play()
    advance(12_000)
    engine.pause()
    rerender({ item: null })

    await expect
      .poll(async () => (await history(db)).map((p) => [p.listened_ms, p.repeated]))
      .toEqual([
        [60_000, false],
        [12_000, true],
      ])
  })

  it("the queue's previous restarting the item ends its play and starts a repeated one", async () => {
    const { db, engine, now, advance } = setup()
    await db.recordings.put(recordingRow('rec-1'))
    const { rerender, control } = harness(db, engine, now, { item: REC, origin: LIST })
    loadAndPlay(engine)
    advance(20_000)
    control().replay(LIST, { restartsPrevious: true })
    advance(12_000)
    engine.pause()
    rerender({ item: null })

    await expect
      .poll(async () => (await history(db)).map((p) => [p.listened_ms, p.skipped, p.repeated]))
      .toEqual([
        [20_000, false, false],
        [12_000, false, true],
      ])
  })

  it('a link is written once, untimed, as it starts in the player', async () => {
    const { db, engine, now, advance } = setup()
    await db.recording_links.put(linkRow('link-1', 'tune-1', { provider: 'bandcamp' }))
    const LINK: PlayerItem = { kind: 'link', id: 'link-1' }
    const { rerender } = harness(db, engine, now, { item: null })
    rerender({ item: LINK, origin: LIST })
    advance(30_000)
    rerender({ item: null, origin: LIST, transition: { skipsPlayUnderWay: true } })

    await expect
      .poll(() => history(db))
      .toEqual([
        {
          item: 'link-1',
          context: 'list',
          tune_id: 'tune-1',
          listened_ms: 0,
          timed: false,
          skipped: false,
          repeated: false,
          opened_externally: false,
          service: 'bandcamp',
        },
      ])
  })

  it('a link opened in its own app or site is written once, untimed, as opened externally', async () => {
    const { db, engine, now } = setup()
    await db.recording_links.put(linkRow('link-1', 'tune-1', { provider: 'spotify' }))
    const { control } = harness(db, engine, now, { item: null })
    control().linkOpenedExternally('link-1', { context: 'row' })

    await expect
      .poll(() => history(db))
      .toEqual([
        {
          item: 'link-1',
          context: 'row',
          tune_id: 'tune-1',
          listened_ms: 0,
          timed: false,
          skipped: false,
          repeated: false,
          opened_externally: true,
          service: 'spotify',
        },
      ])
  })

  it("a play from a tune page's queue is written in the tune context with its tune", async () => {
    const { db, engine, now, advance } = setup()
    await db.recordings.put(recordingRow('rec-1', { tune_id: null }))
    const { rerender } = harness(db, engine, now, {
      item: REC,
      origin: { context: 'tune', tuneId: 'tune-1' },
    })
    loadAndPlay(engine)
    advance(11_000)
    engine.pause()
    rerender({ item: null })

    await expect
      .poll(async () => (await history(db)).map((p) => [p.context, p.tune_id]))
      .toEqual([['tune', 'tune-1']])
  })
})

const TUNE_ROW: PlayOrigin = {
  context: 'row',
  report: { source: 'tune', queue: 'single', trigger: 'chosen' },
}
const LIST_ROW: PlayOrigin = {
  context: 'list',
  listId: 'list-1',
  report: { source: 'list', queue: 'single', trigger: 'chosen' },
}

/** Each playback report's recording or link, how it ended, and whether the system drove it. */
function ends(analytics: ReturnType<typeof recordingAnalytics>) {
  return analytics
    .sends()
    .filter((send) => send.name === 'playback_ended')
    .map(({ props }) => {
      const p = props as Record<string, unknown>
      return [p.recording_id ?? p.link_id, p.ended_by, p.system_controlled]
    })
}

interface PageProps {
  page: boolean
  practice: boolean
}

/**
 * A recording's page that owns the playback, as the player keeps it: practice on the page plays
 * rec-1, and the page leaving unloads the recording in the render after practice closes.
 */
function pageHarness(
  db: CrosstuneDb,
  engine: PlaybackEngine,
  now: () => number,
  analytics: AnalyticsClient,
) {
  const overlay = fakeOverlay()
  function Page({ onLeave, children }: { onLeave: () => void; children: ReactNode }) {
    useEffect(() => onLeave, [onLeave])
    return children
  }
  function Player({ page, practice }: PageProps) {
    const [stopped, setStopped] = useState(false)
    const stop = useCallback(() => setStopped(true), [])
    const control = usePlayLog(engine, stopped ? null : REC, TUNE_ROW, { now })
    return (
      <PlayLogContext.Provider value={control}>
        {page && (
          <Page onLeave={stop}>
            {practice && <Practice id="rec-1" overlay={overlay} now={now} />}
          </Page>
        )}
      </PlayLogContext.Provider>
    )
  }
  const tree = (props: PageProps) => (
    <AnalyticsProvider client={analytics}>
      <DbContext.Provider value={db}>
        <PlaybackEngineContext.Provider value={engine}>
          <Player {...props} />
        </PlaybackEngineContext.Provider>
      </DbContext.Provider>
    </AnalyticsProvider>
  )
  const view = render(tree({ page: true, practice: true }))
  return { rerender: (props: PageProps) => view.rerender(tree(props)) }
}

describe('usePlayLog reports', () => {
  it('reports a tune row play with its kind, tune, and listened time', async () => {
    const { db, engine, now, advance } = setup()
    await db.recordings.put(recordingRow('rec-1', { tune_id: 'tune-1', source: 'upload' }))
    const analytics = recordingAnalytics()
    const { rerender } = harness(db, engine, now, { item: REC, origin: TUNE_ROW }, analytics)
    loadAndPlay(engine)
    advance(3_000)
    engine.pause()
    rerender({ item: null, origin: TUNE_ROW })

    await expect
      .poll(() => analytics.sends())
      .toEqual([
        {
          name: 'playback_ended',
          props: {
            source: 'tune',
            queue: 'single',
            trigger: 'chosen',
            kind: 'imported',
            listened_bucket: '<10s',
            completed: false,
            ended_by: 'closed',
            system_controlled: false,
            tune_id: 'tune-1',
            recording_id: 'rec-1',
          },
        },
      ])
    // Under the threshold, so nothing is written.
    expect(await db.play_events.count()).toBe(0)
  })

  it('ended_by is skipped on item change, closed on close, finished at the end', async () => {
    const { db, element, engine, now, advance } = setup()
    await db.recordings.bulkPut([recordingRow('rec-1'), recordingRow('rec-2')])
    const analytics = recordingAnalytics()
    const { rerender } = harness(db, engine, now, { item: REC, origin: TUNE_ROW }, analytics)
    loadAndPlay(engine)
    advance(60_000)
    element.paused = true
    element.dispatchEvent(new Event('ended'))
    await expect.poll(() => ends(analytics)).toEqual([['rec-1', 'finished', false]])
    engine.play()
    advance(2_000)
    rerender({ item: { kind: 'recording', id: 'rec-2' }, origin: TUNE_ROW })
    await expect.poll(() => ends(analytics)).toHaveLength(2)
    engine.load('blob:rec-2', SPAN, playbackSettings, META)
    engine.play()
    advance(1_000)
    rerender({ item: null, origin: TUNE_ROW })

    await expect
      .poll(() => ends(analytics))
      .toEqual([
        ['rec-1', 'finished', false],
        ['rec-1', 'skipped', false],
        ['rec-2', 'closed', false],
      ])
  })

  it('a media session pause marks the play system controlled', async () => {
    const press = fakeMediaSession()
    const { db, engine, now, advance } = setup()
    await db.recordings.put(recordingRow('rec-1'))
    const analytics = recordingAnalytics()
    const { rerender } = harness(db, engine, now, { item: REC, origin: TUNE_ROW }, analytics)
    loadAndPlay(engine)
    advance(5_000)
    press('pause')
    await expect.poll(() => engine.getState().playing).toBe(false)
    rerender({ item: null, origin: TUNE_ROW })

    await expect.poll(() => ends(analytics)).toEqual([['rec-1', 'closed', true]])
  })

  it('an in-app pause leaves it false', async () => {
    fakeMediaSession()
    const { db, engine, now, advance } = setup()
    await db.recordings.put(recordingRow('rec-1'))
    const analytics = recordingAnalytics()
    const { rerender } = harness(db, engine, now, { item: REC, origin: TUNE_ROW }, analytics)
    loadAndPlay(engine)
    advance(5_000)
    engine.pause()
    rerender({ item: null, origin: TUNE_ROW })

    await expect.poll(() => ends(analytics)).toEqual([['rec-1', 'closed', false]])
  })

  it('a link play from a list row reports no listened or completed', async () => {
    const { db, engine, now } = setup()
    await db.recording_links.put(linkRow('link-1', 'tune-1', { provider: 'youtube' }))
    await db.recordings.put(recordingRow('rec-1'))
    const analytics = recordingAnalytics()
    const LINK: PlayerItem = { kind: 'link', id: 'link-1' }
    const { rerender } = harness(db, engine, now, { item: LINK, origin: LIST_ROW }, analytics)
    rerender({ item: REC, origin: TUNE_ROW })
    await expect.poll(() => ends(analytics)).toHaveLength(1)
    rerender({ item: LINK, origin: LIST_ROW })
    rerender({ item: null, origin: TUNE_ROW })

    const report = {
      source: 'list',
      queue: 'single',
      trigger: 'chosen',
      kind: 'link',
      service: 'youtube',
      system_controlled: false,
      tune_id: 'tune-1',
      link_id: 'link-1',
      list_id: 'list-1',
    }
    await expect
      .poll(() => analytics.sends())
      .toEqual([
        { name: 'playback_ended', props: { ...report, ended_by: 'skipped' } },
        { name: 'playback_ended', props: { ...report, ended_by: 'closed' } },
      ])
  })

  it('Stop ends a link as a pause, and Play after Stop is a new play', async () => {
    const { db, engine, now } = setup()
    await db.recording_links.put(linkRow('link-1', 'tune-1', { provider: 'youtube' }))
    const analytics = recordingAnalytics()
    const LINK: PlayerItem = { kind: 'link', id: 'link-1' }
    const { rerender } = harness(db, engine, now, { item: null, origin: LIST_ROW }, analytics)
    rerender({ item: LINK, origin: LIST_ROW })
    rerender({ item: LINK, origin: LIST_ROW, linkStopped: true })
    await expect.poll(() => ends(analytics)).toEqual([['link-1', 'paused', false]])
    rerender({ item: LINK, origin: LIST_ROW, linkStopped: false })
    rerender({ item: null, origin: LIST_ROW })

    await expect
      .poll(() => ends(analytics))
      .toEqual([
        ['link-1', 'paused', false],
        ['link-1', 'closed', false],
      ])
    await expect.poll(() => db.play_events.count()).toBe(2)
  })

  it('a plain practice visit sends only its play from practice', async () => {
    const { db, engine, now, advance } = setup()
    await db.recordings.put(recordingRow('rec-1', { tune_id: 'tune-1' }))
    const analytics = recordingAnalytics()
    const { rerender } = harness(
      db,
      engine,
      now,
      { item: REC, origin: TUNE_ROW, overlayId: 'rec-1' },
      analytics,
    )
    loadAndPlay(engine)
    advance(40_000)
    engine.pause()
    rerender({ item: REC, origin: TUNE_ROW, overlayId: null })

    await expect
      .poll(() => analytics.sends())
      .toEqual([
        {
          name: 'playback_ended',
          props: expect.objectContaining({
            source: 'recording',
            ended_by: 'closed',
            recording_id: 'rec-1',
          }),
        },
      ])
    // The visit's outcome is settled before its play is reported, so a practice report would
    // already be here.
    expect(analytics.sends().map((send) => send.name)).toEqual(['playback_ended'])
  })

  it('practice_ended reports a visit that played a loop, and no play', async () => {
    const { db, engine, now, advance } = setup()
    await db.recordings.put(recordingRow('rec-1', { tune_id: 'tune-1' }))
    const analytics = recordingAnalytics()
    const { rerender } = harness(
      db,
      engine,
      now,
      { item: REC, origin: TUNE_ROW, overlayId: 'rec-1' },
      analytics,
    )
    loadAndPlay(engine)
    engine.setLoop({ id: 'loop-1', label: 'B part', fromS: 10, toS: 20 })
    engine.setRepeat(true)
    advance(40_000)
    engine.pause()
    rerender({ item: REC, origin: TUNE_ROW, overlayId: null })

    await expect
      .poll(() => analytics.sends())
      .toEqual([
        {
          name: 'practice_ended',
          props: {
            source: 'player',
            duration_bucket: '30s-2m',
            used_loops: true,
            used_speed: false,
            used_pitch: false,
            used_isolate: false,
            kind: 'recorded',
            recording_id: 'rec-1',
            tune_id: 'tune-1',
          },
        },
      ])
  })

  it('a tab hidden while paused ends the play as paused, and a closed page as closed', async () => {
    const { db, engine, now, advance } = setup()
    await db.recordings.put(recordingRow('rec-1'))
    const analytics = recordingAnalytics()
    harness(db, engine, now, { item: REC, origin: TUNE_ROW }, analytics)
    loadAndPlay(engine)
    advance(5_000)
    engine.pause()
    hidePage()
    await expect.poll(() => ends(analytics)).toEqual([['rec-1', 'paused', false]])
    showPage()
    engine.play()
    advance(5_000)
    window.dispatchEvent(new PageTransitionEvent('pagehide'))

    await expect
      .poll(() => ends(analytics))
      .toEqual([
        ['rec-1', 'paused', false],
        ['rec-1', 'closed', false],
      ])
  })

  it('practice hidden while paused ends its play as paused', async () => {
    const { db, engine, now, advance } = setup()
    await db.recordings.put(recordingRow('rec-1'))
    const analytics = recordingAnalytics()
    harness(db, engine, now, { item: REC, origin: TUNE_ROW, overlayId: 'rec-1' }, analytics)
    loadAndPlay(engine)
    advance(5_000)
    engine.pause()
    hidePage()

    await expect.poll(() => ends(analytics)).toEqual([['rec-1', 'paused', false]])
  })

  it('practice closing with the page reports no play for the hand-off back to itself', async () => {
    const { db, engine } = setup()
    // A clock that moves on with every read, so any hand-off play would have length.
    let t = Date.parse('2026-03-01T12:00:00.000Z')
    const now = () => (t += 1)
    await db.recordings.put(recordingRow('rec-1'))
    const analytics = recordingAnalytics()
    const { rerender } = harness(
      db,
      engine,
      now,
      { item: REC, origin: TUNE_ROW, overlayId: 'rec-1' },
      analytics,
    )
    loadAndPlay(engine)
    t += 20_000
    window.dispatchEvent(new PageTransitionEvent('pagehide'))
    t += 20_000
    engine.pause()
    rerender({ item: REC, origin: TUNE_ROW, overlayId: null })

    const visits = () =>
      analytics
        .sends()
        .map((send) => send.props as { source?: string; listened_bucket?: string })
        .map((props) => [props.source, props.listened_bucket])
    await expect.poll(visits).toEqual([
      ['recording', '10-30s'],
      ['recording', '10-30s'],
    ])
  })

  it('practice handing its play back as the page goes reports the play once', async () => {
    const { db, engine } = setup()
    // A clock that moves on with every read, so any play between hand-back and stop has length.
    let t = Date.parse('2026-03-01T12:00:00.000Z')
    const now = () => (t += 1)
    await db.recordings.put(recordingRow('rec-1'))
    const analytics = recordingAnalytics()
    const { rerender } = pageHarness(db, engine, now, analytics)
    loadAndPlay(engine)
    t += 20_000
    rerender({ page: false, practice: false })

    await expect.poll(() => ends(analytics)).toEqual([['rec-1', 'closed', false]])
    expect(analytics.sends().map((send) => send.name)).toEqual(['playback_ended'])
  })

  it('a play after practice hands back on a page that stays is a play of its own', async () => {
    const { db, engine, now, advance } = setup()
    await db.recordings.put(recordingRow('rec-1'))
    const analytics = recordingAnalytics()
    const { rerender } = pageHarness(db, engine, now, analytics)
    loadAndPlay(engine)
    advance(20_000)
    rerender({ page: true, practice: false })
    advance(3_000)
    rerender({ page: false, practice: false })

    await expect
      .poll(() =>
        analytics
          .sends()
          .map((send) => send.props as { source?: string; listened_bucket?: string })
          .map((props) => [props.source, props.listened_bucket]),
      )
      .toEqual([
        ['recording', '10-30s'],
        ['recording', '<10s'],
      ])
  })
})
