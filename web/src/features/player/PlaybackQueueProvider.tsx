import Dexie from 'dexie'
import { useLiveQuery } from 'dexie-react-hooks'
import {
  useEffect,
  useEffectEvent,
  useMemo,
  useRef,
  useState,
  useSyncExternalStore,
  type ReactNode,
} from 'react'
import { useAnalytics } from '../../usage/AnalyticsProvider'
import { usePlayingRecordings } from '../../billing/usePlayingRecordings'
import type { Trigger } from '../../usage/events'
import { createPlaybackReporter } from '../../usage/playbackReporter'
import { useDb } from '../../db/DbProvider'
import type { CrosstuneDb } from '../../db/schema'
import { useOnline } from '../../sync/SyncProvider'
import { useLatest } from '../../ui/useLatest'
import {
  createQueue,
  cycleRepeat as nextRepeat,
  follow,
  hasNext,
  hasShuffleAndRepeat,
  itemOfSourceKey,
  jump as jumpTo,
  next as nextInQueue,
  previous as previousInQueue,
  repeatFor,
  setShuffled,
  upcomingKeys,
  type Queue,
  type QueueKey,
  type QueueSource,
  type RepeatMode,
} from './playQueue'
import { usePlaybackEngine } from './PlaybackEngineProvider'
import { NOTHING_LEFT } from './playerCopy'
import { playableKeys, readQueueContents, type QueueContents, type Reach } from './queueContents'
import {
  analyticsQueueOf,
  isSameSource,
  LoadFailedContext,
  PlaybackQueueActionsContext,
  PlaybackQueueContext,
  REPEAT_KEY,
  SHUFFLE_KEY,
  type ActiveQueue,
  type PlaybackQueue,
  type PlaybackQueueActions,
  type QueueEnd,
  type QueueStep,
} from './usePlaybackQueue'
import { usePlayer } from './usePlayer'
import { useQueueMediaSession } from './useQueueMediaSession'
import { playsOrLoaded } from './useRecordingHeldBack'
import { readStored, writeStored } from '../../platform/storage'
import type { PlayerItem } from '../../domain/playerItem'
import { TUNE_ROW_ORIGIN, type PlayAttribution, type PlayOrigin } from './playLog'

interface Run {
  db: CrosstuneDb
  source: QueueSource
  name: string
  queue: Queue
}

/** Why a source stopped, in the database it played from. */
interface EndNotice {
  db: CrosstuneDb
  message: string
}

const REPEAT_MODES: readonly RepeatMode[] = ['off', 'list', 'one']
const NO_KEYS: readonly QueueKey[] = []
const NO_PASSED_OVER: ReadonlySet<QueueKey> = new Set()
const NO_LIST_ITEMS: ReadonlyMap<QueueKey, string> = new Map()

function createStore<T>() {
  let value: T | null = null
  const listeners = new Set<() => void>()
  return {
    get: () => value,
    set: (next: T | null) => {
      value = next
      for (const listener of listeners) listener()
    },
    subscribe: (listener: () => void) => {
      listeners.add(listener)
      return () => void listeners.delete(listener)
    },
  }
}

function storedRepeat(): RepeatMode {
  const raw = readStored(REPEAT_KEY)
  return REPEAT_MODES.find((mode) => mode === raw) ?? 'off'
}

/** How a play from `source` reports. */
function attribution(source: QueueSource, trigger: Trigger): PlayAttribution {
  return { source: source.kind, queue: analyticsQueueOf(source), trigger }
}

function originOf(source: QueueSource, trigger: Trigger): PlayOrigin {
  const report = attribution(source, trigger)
  return source.kind === 'list'
    ? { context: 'list', listId: source.listId, report }
    : { context: 'tune', tuneId: source.tuneId, report }
}

function sameOrder(a: readonly QueueKey[], b: readonly QueueKey[]): boolean {
  return a.length === b.length && a.every((key, i) => key === b[i])
}

/** Whether a follow left `queue` as `was`, so nothing needs committing. */
function unchanged(queue: Queue, was: Queue): boolean {
  return (
    queue.index === was.index &&
    queue.currentRemoved === was.currentRemoved &&
    sameOrder(queue.order, was.order) &&
    sameOrder(queue.listOrder, was.listOrder)
  )
}

/**
 * Plays a list's tunes or a tune page's sources as one queue through the one player. What each
 * item plays is chosen when its turn comes, from what the source shows then, so an item that
 * cannot play is passed over. The queue follows edits to its source as it plays. Anything else
 * loading into the player, or the player closing, detaches the queue. Mount it inside
 * `PlayerProvider`.
 */
export function PlaybackQueueProvider({
  children,
  random = Math.random,
  read = readQueueContents,
}: {
  children: ReactNode
  /** Draws for the shuffle; tests pass a seeded one. */
  random?: () => number
  /** Reads what a source can play for a start or a turn; tests hold it to reach a turn
   * mid-read. */
  read?: (db: CrosstuneDb, source: QueueSource) => Promise<QueueContents | null>
}) {
  const db = useDb()
  const engine = usePlaybackEngine()
  const analytics = useAnalytics()
  const player = usePlayer()
  const playerRef = useLatest(player)
  const online = useOnline()
  const onlineRef = useLatest(online)
  const playingRecordings = usePlayingRecordings()
  const playingRef = useLatest(playingRecordings)
  const dbRef = useLatest(db)

  const [repeat, setRepeat] = useState(storedRepeat)
  const repeatRef = useLatest(repeat)
  const shuffleRef = useRef<boolean | null>(null)
  const preferShuffle = () => (shuffleRef.current ??= readStored(SHUFFLE_KEY) === 'true')
  const chooseShuffle = (on: boolean) => {
    shuffleRef.current = on
    writeStored(SHUFFLE_KEY, String(on))
  }

  // A store rather than state, since async turns and effects read and write it between
  // renders. Its queue is where the source is headed, set the moment a move is asked for, so a
  // second move or a shuffle during a pending turn builds on the first.
  const [runs] = useState(createStore<Run>)
  const run = useSyncExternalStore(runs.subscribe, runs.get)
  const commit = runs.set
  // Why the last source stopped, shown on the bar with the player closed until `end` or another
  // play. A store like the run's, so a stop shows its message in the render that drops the run.
  const [ends] = useState(createStore<EndNotice>)
  const ended = useSyncExternalStore(ends.subscribe, ends.get)
  // The item the queue last handed the player. Identity, not id, tells the queue's load from
  // another surface playing the same item.
  const ownItem = useRef<PlayerItem | null>(null)
  // The engine's load count when `ownItem` was handed over: a failure counts against the item
  // only once the engine has loaded since.
  const handedAt = useRef(0)
  // The item a failure was last counted against, so one item counts once.
  const counted = useRef<PlayerItem | null>(null)
  // The key `ownItem` plays, to return to when a step back finds nothing.
  const loadedKey = useRef<QueueKey | null>(null)
  // Items passed over or failed since one last played, and how many of those failed to load.
  const misses = useRef(0)
  const failures = useRef(0)
  // The queue items that reached playing in this run, which a list's end reports as its count.
  const playedKeys = useRef(new Set<QueueKey>())
  // Bumped by every move, so a turn still reading the database gives way to a later one.
  const generation = useRef(0)
  const pendingTurn = useRef<number | null>(null)
  // A start is reading its source; anything played meanwhile cancels it. The source playing
  // until then plays on, so its own turns never cancel a start.
  const starting = useRef(false)
  const startTurn = useRef(0)
  // What moved the queue last, which an item passed over hands on to the one that plays.
  const trigger = useRef<Trigger>('chosen')
  // A list start not yet reported, sent once its first tune loads.
  const unreportedStart = useRef<{
    shuffle: boolean
    repeat: RepeatMode
    count: number
    listId: string
  } | null>(null)
  // A playlist's start reads no rows.
  const reporter = useMemo(() => createPlaybackReporter(analytics, null), [analytics])

  const holdsOwn = () => ownItem.current !== null && playerRef.current.item === ownItem.current
  /** The run while its own item is in the player and no turn is pending. */
  const settled = () => {
    const current = runs.get()
    return current && pendingTurn.current === null && holdsOwn() ? current : null
  }
  const repeatOf = (current: Run): RepeatMode => repeatFor(current.queue, repeatRef.current)

  /** Reports a list's end. A list that never sent its start reports no end either, so every
   * `playlist_ended` pairs with a `playlist_started`. */
  const reportListEnd = (ending: Run, reason: QueueEnd) => {
    if (ending.source.kind !== 'list' || unreportedStart.current !== null) return
    reporter.playlistEnded({
      endedBy: reason,
      count: playedKeys.current.size,
      listId: ending.source.listId,
    })
  }

  /** Drops the run as it ends for `reason`, which a list's end reports, and any end message. */
  const detach = (reason: QueueEnd) => {
    const ending = runs.get()
    if (ending) reportListEnd(ending, reason)
    if (ends.get()) ends.set(null)
    clearRun()
  }

  const clearRun = () => {
    playedKeys.current = new Set()
    generation.current += 1
    pendingTurn.current = null
    unreportedStart.current = null
    ownItem.current = null
    loadedKey.current = null
    commit(null)
  }

  /** What reaches the source's items now. Only the queue's own item, which `load` replays in
   * place, counts while it lost its place: the player refuses a fresh play of any other. */
  const reachNow = (): Reach => {
    const own = holdsOwn() ? ownItem.current : null
    const loadedId = own?.kind === 'recording' ? own.id : null
    return {
      online: onlineRef.current,
      plays: playsOrLoaded(playingRef.current.plays, loadedId),
    }
  }

  const resolve = (contents: QueueContents, key: QueueKey | null): PlayerItem | null =>
    key === null ? null : contents.itemFor(key, reachNow())

  /** Hands `item` to the player. `skipped` says a next, previous, or jump ended the play
   * before it, which is then written as skipped. */
  const load = (item: PlayerItem, current: Run, skipped: boolean) => {
    loadedKey.current = current.queue.current
    const origin = originOf(current.source, trigger.current)
    const own = holdsOwn() ? ownItem.current : null
    if (own?.id === item.id && own.kind === item.kind) {
      // The player keeps an item it already holds loaded, so replaying it is a restart. A step
      // that lands on it keeps its play going; an end that replays it starts a fresh play.
      if (!skipped) playerRef.current.play(own, { origin, transition: { restartsPrevious: true } })
      engine.seek(0)
      engine.play()
      return
    }
    ownItem.current = item
    handedAt.current = engine.loads
    counted.current = null
    playerRef.current.play(item, { origin, transition: { skipsPlayUnderWay: skipped } })
    const start = unreportedStart.current
    if (start) {
      unreportedStart.current = null
      reporter.playlistStarted(start)
    }
  }

  /** Restarts the queue's own item from its start, as previous does with nothing before it. */
  const restartOwn = (current: Run) => {
    engine.seek(0)
    const own = holdsOwn() ? ownItem.current : null
    if (!own) return
    playerRef.current.play(own, {
      origin: originOf(current.source, 'previous'),
      transition: { restartsPrevious: true },
    })
  }

  /** Stops the source where nothing left in it can play, keeping the message on the bar until
   * `end` or another play. A list's end reports now, as finished, since the player's close that
   * follows is not the person's. */
  const stopWithMessage = (current: Run) => {
    reportListEnd(current, 'finished')
    clearRun()
    ends.set({ db: current.db, message: NOTHING_LEFT })
    playerRef.current.close()
  }

  /** Off the end with repeat off. Only items passed over since the last one played end the
   * source as its last item ending would; a failure, or nothing played yet, has nothing left. */
  const endAfterLastItem = (current: Run) => {
    if (failures.current > 0 || !holdsOwn()) return stopWithMessage(current)
    engine.pause()
    detach('finished')
  }

  /** Heads for `queue` and plays the item it is on, as `moved` started it. */
  const move = (
    current: Run,
    queue: Queue,
    direction: QueueStep,
    moved: Trigger,
    skipped = false,
  ) => {
    trigger.current = moved
    commit({ ...current, queue })
    void settle(direction, skipped)
  }

  /**
   * Plays the item the run's queue is on, or passes on from it while items cannot play:
   * forward, where running out ends the source, or back, where running out restarts the item
   * that was playing.
   */
  const settle = async (direction: QueueStep, skipped: boolean, preread?: QueueContents) => {
    const source = runs.get()?.source
    if (source === undefined) return
    const turn = ++generation.current
    pendingTurn.current = turn
    let contents: QueueContents | null
    try {
      contents = preread ?? (await read(db, source))
    } catch (error) {
      // A database switch, as a sign-out makes, detaches the run (`onDb`), which clears the
      // pending turn, so a turn still reading has nothing left to do.
      if (error instanceof Dexie.DatabaseClosedError) return
      throw error
    }
    if (turn !== generation.current) return
    pendingTurn.current = null
    const base = runs.get()
    if (!base) return
    // A source deleted while it plays ends as its last item ending would, with nothing to say.
    if (!contents) {
      engine.pause()
      detach('finished')
      return
    }
    const current: Run = { ...base, name: contents.name }
    let queue = current.queue
    for (;;) {
      const item = resolve(contents, queue.current)
      if (item) {
        const target = { ...current, queue }
        commit(target)
        load(item, target, skipped)
        return
      }
      if (direction === 'back') {
        const back = previousInQueue(queue, 0)
        if (back.restart) {
          const loaded =
            loadedKey.current === null ? null : jumpTo(current.queue, loadedKey.current)
          commit({ ...current, queue: loaded ?? queue })
          restartOwn(current)
          return
        }
        queue = back.queue
        continue
      }
      misses.current += 1
      if (misses.current >= queue.count) return stopWithMessage(current)
      const moved = nextInQueue(queue, { manual: true, repeat: repeatOf(current), random })
      if (moved.ended) return endAfterLastItem(current)
      queue = moved.queue
    }
  }

  /** The queue's own item could not play: count it and move on. */
  const failed = (current: Run) => {
    if (counted.current === ownItem.current) return
    counted.current = ownItem.current
    misses.current += 1
    failures.current += 1
    if (misses.current >= current.queue.count) return stopWithMessage(current)
    const moved = nextInQueue(current.queue, { manual: true, repeat: repeatOf(current), random })
    if (moved.ended) stopWithMessage(current)
    else move(current, moved.queue, 'forward', trigger.current)
  }

  // The engine sends no end for an embed, so a link waits for next or previous.
  const onEnded = useEffectEvent(() => {
    const current = settled()
    if (!current || ownItem.current?.kind !== 'recording') return
    trigger.current = 'auto_advance'
    const repeat = repeatOf(current)
    if (repeat === 'one' && !current.queue.currentRemoved) {
      load(ownItem.current!, current, false)
      return
    }
    const moved = nextInQueue(current.queue, { manual: false, repeat, random })
    // The last item stays loaded and paused where it ended.
    if (moved.ended) detach('finished')
    else move(current, moved.queue, 'forward', 'auto_advance')
  })

  const onEngineFailed = useEffectEvent(() => {
    const current = settled()
    if (current && engine.loads > handedAt.current) failed(current)
  })

  const onLoadFailed = (recordingId: string) => {
    const current = settled()
    const own = ownItem.current
    if (current && own?.kind === 'recording' && own.id === recordingId) failed(current)
  }

  const onPlaying = useEffectEvent(() => {
    if (!settled()) return
    misses.current = 0
    failures.current = 0
    if (loadedKey.current !== null) playedKeys.current.add(loadedKey.current)
  })

  useEffect(() => engine.onEnded(onEnded), [engine])
  useEffect(() => {
    let wasFailed = engine.getState().failed
    return engine.subscribe((state) => {
      const newlyFailed = state.failed && !wasFailed
      wasFailed = state.failed
      if (state.playing) onPlaying()
      if (newlyFailed) onEngineFailed()
    })
  }, [engine])
  // Nothing in flight plays or seeks once the provider is gone.
  useEffect(
    () => () => {
      generation.current += 1
      startTurn.current += 1
    },
    [],
  )

  // Anything but the queue's own item in the player, or the player closing, detaches. A
  // stopped source's message stays through the close it caused, until `end` or another play.
  const onItem = useEffectEvent((item: PlayerItem | null) => {
    if (item === ownItem.current) return
    if (starting.current && item !== null) {
      starting.current = false
      startTurn.current += 1
    }
    if (item !== null && ends.get()) ends.set(null)
    if (runs.get()) detach(item === null ? 'closed' : 'replaced')
  })
  useEffect(() => {
    onItem(player.item)
  }, [player.item])

  // A run belongs to one user's database; a switch ends it, message and all.
  const seenDb = useRef(db)
  const onDb = useEffectEvent(() => {
    if (seenDb.current === db) return
    seenDb.current = db
    detach('closed')
  })
  useEffect(() => {
    onDb()
  }, [db])

  // The source read again on every change to it, so the queue follows edits and the name
  // shows a rename. Read with the database's own reader, since a live query tracks only the
  // tables it reads. A run keeps its source object through every move, so only a new run
  // starts a new read.
  const followed = run?.source ?? null
  const latest = useLiveQuery(
    async () =>
      followed && { db, source: followed, contents: await readQueueContents(db, followed) },
    [db, followed],
  )
  const onLatest = useEffectEvent((snapshot: NonNullable<typeof latest>) => {
    const current = runs.get()
    if (!current || current.db !== snapshot.db) return
    if (!isSameSource(current.source, snapshot.source)) return
    // A source gone ends at the next turn, which reads it again.
    if (!snapshot.contents) return
    // An item already queued stays while the source holds it, playable or not, and is passed
    // over at its turn; a new one joins only when it can play.
    const { keys, itemFor } = snapshot.contents
    const queued = new Set(current.queue.listOrder)
    const reach = reachNow()
    const followedQueue = follow(
      current.queue,
      keys.filter((key) => queued.has(key) || itemFor(key, reach) !== null),
      random,
    )
    const queue = unchanged(followedQueue, current.queue) ? current.queue : followedQueue
    const name = snapshot.contents.name
    if (queue === current.queue && name === current.name) return
    commit({ ...current, name, queue })
  })
  useEffect(() => {
    if (latest) onLatest(latest)
  }, [latest])

  const begin = async (
    source: QueueSource,
    { shuffle, at }: { shuffle: boolean; at?: QueueKey },
  ) => {
    const turn = ++startTurn.current
    starting.current = true
    // Inside the tap, so iOS grants audio before the source's first item asks for it.
    engine.prime()
    let contents: QueueContents | null
    try {
      contents = await read(db, source)
    } catch (error) {
      // A database switch, as a sign-out makes, leaves this start nothing to play.
      if (!(error instanceof Dexie.DatabaseClosedError)) throw error
      contents = null
    }
    if (turn !== startTurn.current) return
    starting.current = false
    if (dbRef.current !== db || !contents) return
    const playable = playableKeys(contents, {
      online: onlineRef.current,
      plays: playingRef.current.plays,
    })
    // A tapped source the queue cannot play plays alone, so the player shows its own error.
    const tapped =
      source.kind === 'tune' && at !== undefined && !playable.includes(at)
        ? itemOfSourceKey(at)
        : null
    if (tapped) {
      detach('replaced')
      playerRef.current.play(tapped, { origin: TUNE_ROW_ORIGIN })
      return
    }
    // A source with nothing to play leaves whatever plays alone.
    if (playable.length === 0) return
    detach('replaced')
    misses.current = 0
    failures.current = 0
    playerRef.current.close()
    const created = createQueue(playable, { source: source.kind, shuffled: shuffle, random })
    const queue = (at === undefined ? null : jumpTo(created, at)) ?? created
    trigger.current = 'chosen'
    if (source.kind === 'list') {
      chooseShuffle(shuffle)
      unreportedStart.current = {
        shuffle,
        repeat: repeatRef.current,
        count: queue.count,
        listId: source.listId,
      }
    }
    commit({ db, source, name: contents.name, queue })
    await settle('forward', false, contents)
  }

  const startList: PlaybackQueue['startList'] = (listId, options = {}) =>
    begin({ kind: 'list', listId }, { shuffle: options.shuffle ?? preferShuffle(), at: options.at })

  const startTune: PlaybackQueue['startTune'] = (tuneId, options = {}) =>
    begin({ kind: 'tune', tuneId }, { shuffle: false, at: options.at })

  const jump = (key: QueueKey) => {
    const current = runs.get()
    if (!current) return false
    const queue = jumpTo(current.queue, key)
    if (!queue) return false
    engine.prime()
    move(current, queue, 'forward', 'chosen', true)
    return true
  }

  const next = () => {
    const current = runs.get()
    if (!current) return
    engine.prime()
    const moved = nextInQueue(current.queue, { manual: true, repeat: repeatOf(current), random })
    if (!moved.ended) {
      move(current, moved.queue, 'forward', 'skip', true)
    } else {
      engine.pause()
      detach('finished')
    }
  }

  const previous = () => {
    const current = runs.get()
    if (!current) return
    engine.prime()
    // A pending turn has not reached the engine, whose position is still the last item's. An
    // embed's position is the service's own, so previous goes back one.
    const pending = pendingTurn.current !== null
    const elapsed =
      pending || ownItem.current?.kind !== 'recording' ? 0 : engine.getState().positionMs
    const back = previousInQueue(current.queue, elapsed)
    if (!back.restart) {
      move(current, back.queue, 'back', 'previous', true)
    } else if (!pending && ownItem.current?.kind === 'recording') {
      // An embed's position belongs to the service, so previous at the first source leaves it.
      restartOwn(current)
    }
  }

  const toggleShuffle = () => {
    const current = runs.get()
    if (current && !hasShuffleAndRepeat(current.source.kind)) return
    const on = !(current?.queue.shuffled ?? preferShuffle())
    chooseShuffle(on)
    if (current) {
      commit({ ...current, queue: setShuffled(current.queue, on, random) })
      reporter.shuffleChanged(on)
    }
  }

  const cycleRepeat = () => {
    const current = runs.get()
    if (current && !hasShuffleAndRepeat(current.source.kind)) return
    const mode = nextRepeat(repeatRef.current)
    writeStored(REPEAT_KEY, mode)
    setRepeat(mode)
    if (current) reporter.repeatChanged(mode)
  }

  const end = (reason: QueueEnd) => {
    const ours = holdsOwn()
    // Ending also drops a start still reading its source, so nothing begins after the end.
    starting.current = false
    startTurn.current += 1
    detach(reason)
    if (ours) playerRef.current.close()
  }

  // Stable for consumers; each call runs the latest render's action.
  const actionsRef = useLatest({
    startList,
    startTune,
    jump,
    next,
    previous,
    toggleShuffle,
    cycleRepeat,
    end,
  })
  const actions = useMemo<Omit<PlaybackQueue, 'active' | 'endMessage'>>(
    () => ({
      startList: (listId, options) => actionsRef.current.startList(listId, options),
      startTune: (tuneId, options) => actionsRef.current.startTune(tuneId, options),
      jump: (key) => actionsRef.current.jump(key),
      next: () => actionsRef.current.next(),
      previous: () => actionsRef.current.previous(),
      toggleShuffle: () => actionsRef.current.toggleShuffle(),
      cycleRepeat: () => actionsRef.current.cycleRepeat(),
      end: (reason) => actionsRef.current.end(reason),
    }),
    [actionsRef],
  )
  const loadFailedRef = useLatest(onLoadFailed)
  const reportLoadFailed = useMemo(
    () => (recordingId: string) => loadFailedRef.current(recordingId),
    [loadFailedRef],
  )

  // Checked during render, so the render that sees a new database never shows the last one's.
  const shown = run?.db === db ? run : null
  // Read in render: the refs change only alongside a commit of the run or a new player item,
  // so a render follows each change. The player itself, not its ref, which lags a render.
  const isSettled =
    shown !== null &&
    pendingTurn.current === null &&
    ownItem.current !== null &&
    player.item === ownItem.current
  const shownQueue = shown?.queue
  const shownContents =
    shown && latest?.db === shown.db && isSameSource(latest.source, shown.source)
      ? latest.contents
      : null
  const latestUpcoming = useMemo(
    () => (shownQueue ? upcomingKeys(shownQueue, shownContents?.keys ?? null) : NO_KEYS),
    [shownQueue, shownContents],
  )
  // The same array while the keys are, since a list screen reads a new array as a new order.
  const [upcoming, setUpcoming] = useState(latestUpcoming)
  const upcomingChanged = !sameOrder(upcoming, latestUpcoming)
  if (upcomingChanged) setUpcoming(latestUpcoming)
  const shownUpcoming = upcomingChanged ? latestUpcoming : upcoming
  const passedOver = useMemo(() => {
    if (!shownContents || !shownQueue) return NO_PASSED_OVER
    const queued = new Set(shownQueue.order)
    const reach = { online, plays: playingRecordings.plays }
    return new Set(
      shownUpcoming.filter((key) => !queued.has(key) || shownContents.itemFor(key, reach) === null),
    )
  }, [shownContents, shownQueue, shownUpcoming, online, playingRecordings])
  const active = useMemo<ActiveQueue | null>(() => {
    if (!shown) return null
    const { queue, source } = shown
    const going = queue.count > 1
    return {
      source,
      name: shown.name,
      key: queue.current,
      position: queue.position,
      count: queue.count,
      upcoming: shownUpcoming,
      passedOver,
      titles: shownContents?.titles ?? null,
      listItems: shownContents?.listItems ?? NO_LIST_ITEMS,
      shuffled: queue.shuffled,
      repeat: repeatFor(queue, repeat),
      canGoNext: going && hasNext(queue, repeat),
      canGoPrevious: going,
      settled: isSettled,
    }
  }, [shown, repeat, isSettled, shownUpcoming, passedOver, shownContents])

  const endMessage = ended?.db === db ? ended.message : null
  const value = useMemo<PlaybackQueue>(
    () => ({ active, endMessage, ...actions }),
    [active, endMessage, actions],
  )
  const activeRef = useLatest(active)
  const actionsNow = useMemo<PlaybackQueueActions>(
    () => ({ ...actions, activeNow: () => activeRef.current }),
    [actions, activeRef],
  )
  useQueueMediaSession(value)
  return (
    <PlaybackQueueActionsContext value={actionsNow}>
      <PlaybackQueueContext.Provider value={value}>
        <LoadFailedContext.Provider value={reportLoadFailed}>{children}</LoadFailedContext.Provider>
      </PlaybackQueueContext.Provider>
    </PlaybackQueueActionsContext>
  )
}
