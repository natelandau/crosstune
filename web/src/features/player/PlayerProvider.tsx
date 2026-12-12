import { useCallback, useMemo, useRef, useState, type ReactNode } from 'react'
import { usePlayingRecordings } from '../../billing/usePlayingRecordings'
import { useDb } from '../../db/DbProvider'
import { useLatest } from '../../ui/useLatest'
import { visibleMain } from '../../platform/visibleMain'
import { usePlaybackEngine } from './PlaybackEngineProvider'
import { PagePlaybackContext, type PagePlayback } from './pagePlayback'
import { NO_TRANSITION, tappedFrom, type PlayOrigin, type PlayTransition } from './playLog'
import { PlayLogContext, usePlayLog } from './usePlayLog'
import {
  FROM_THE_START,
  isPlaying,
  PlayerContext,
  type Player,
  type PlayOptions,
  type PlayStart,
} from './usePlayer'
import type { PlayerItem } from '../../domain/playerItem'

const DOCK_ORIGIN: PlayOrigin = { context: 'dock', report: tappedFrom('player') }

/** What `play` loaded, and how it asked. */
interface LoadedItem {
  item: PlayerItem
  origin: PlayOrigin
  start: PlayStart
  fromPage: boolean
  transition: PlayTransition
}

export function PlayerProvider({
  children,
  now,
}: {
  children: ReactNode
  /** The play log's clock; tests pass one they move on. */
  now?: () => number
}) {
  const engine = usePlaybackEngine()
  const [loaded, setLoaded] = useState<LoadedItem | null>(null)
  // The load whose link was stopped, so any later load, even of the same link, plays.
  const [stoppedLoad, setStoppedLoad] = useState<LoadedItem | null>(null)
  const linkStopped = loaded !== null && loaded === stoppedLoad
  const loadedRef = useLatest(loaded)
  const item = loaded?.item ?? null
  const itemRef = useLatest(item)
  const opener = useRef<HTMLElement | null>(null)

  // A loaded item belongs to one user's database. Clearing it during the render that sees a
  // new database keeps the dock from showing the previous user's recording while the new
  // read is pending.
  const db = useDb()
  const [itemDb, setItemDb] = useState(db)
  if (db !== itemDb) {
    setItemDb(db)
    setLoaded(null)
  }
  // A new limit, as when Premium ends on the clock, unloads a recording the plan no longer plays
  // in the render that sees it. Under one limit the loaded recording stays, even when a sync
  // brings an older recording that takes its place.
  const playing = usePlayingRecordings()
  const playingRef = useLatest(playing)
  const [judgedLimit, setJudgedLimit] = useState(playing.limit)
  if (playing.limit !== judgedLimit) {
    setJudgedLimit(playing.limit)
    if (loaded?.item.kind === 'recording' && !playing.plays(loaded.item.id)) setLoaded(null)
  }

  // One entry per shown page, so a page of the same recording mounting as another unmounts, in
  // one commit, keeps the playback going.
  const [pages, setPages] = useState<readonly string[]>([])
  const onPage = item?.kind === 'recording' && pages.includes(item.id)
  // Leaving the page that started the playback stops it, so no dock shows for it.
  if (loaded?.fromPage && !onPage) setLoaded(null)
  const showPage = useCallback((recordingId: string) => {
    setPages((shown) => [...shown, recordingId])
    return () =>
      setPages((shown) => {
        const at = shown.indexOf(recordingId)
        return at < 0 ? shown : shown.toSpliced(at, 1)
      })
  }, [])
  const pagePlayback = useMemo<PagePlayback>(() => ({ onPage, showPage }), [onPage, showPage])

  const playLog = usePlayLog(engine, item, loaded?.origin ?? DOCK_ORIGIN, {
    transition: loaded?.transition,
    now,
    linkStopped,
  })

  const play = useCallback(
    (
      next: PlayerItem,
      {
        origin = DOCK_ORIGIN,
        at = 0,
        loop = null,
        fromPage = false,
        transition = NO_TRANSITION,
      }: PlayOptions = {},
    ) => {
      if (transition.restartsPrevious && isPlaying({ item: itemRef.current }, next)) {
        playLog.replay(origin, transition)
        return
      }
      if (next.kind === 'recording' && !playingRef.current.plays(next.id)) return
      const active = document.activeElement
      opener.current = active instanceof HTMLElement && active !== document.body ? active : null
      // Synchronous, inside the tap, so iOS has already granted the AudioContext by the
      // time an audio stage needs it.
      if (next.kind === 'recording') engine.prime()
      setLoaded({ item: next, origin, start: { at, loop }, fromPage, transition })
    },
    [engine, playingRef, itemRef, playLog],
  )
  const close = useCallback(() => setLoaded(null), [])
  const stopLink = useCallback(() => {
    const current = loadedRef.current
    if (current?.item.kind === 'link') setStoppedLoad(current)
  }, [loadedRef])
  const restartLink = useCallback(() => setStoppedLoad(null), [])
  const returnFocus = useCallback(() => {
    const target = opener.current?.isConnected ? opener.current : visibleMain()
    target?.focus()
  }, [])

  const start = loaded?.start ?? FROM_THE_START
  const appliesSavedSettings = loaded?.fromPage ?? false
  const player = useMemo<Player>(
    () => ({
      item,
      start,
      origin: loaded?.origin,
      appliesSavedSettings,
      play,
      close,
      linkStopped,
      stopLink,
      restartLink,
      returnFocus,
    }),
    [
      item,
      start,
      loaded?.origin,
      appliesSavedSettings,
      play,
      close,
      linkStopped,
      stopLink,
      restartLink,
      returnFocus,
    ],
  )
  return (
    <PlayerContext.Provider value={player}>
      <PagePlaybackContext.Provider value={pagePlayback}>
        <PlayLogContext.Provider value={playLog}>{children}</PlayLogContext.Provider>
      </PagePlaybackContext.Provider>
    </PlayerContext.Provider>
  )
}
