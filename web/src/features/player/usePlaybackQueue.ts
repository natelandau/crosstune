import { createContext, useContext, useMemo } from 'react'
import type { Queue as AnalyticsQueue, QueueEnd } from '../../usage/events'
import type { PlayerItem } from '../../domain/playerItem'
import { sourceKey, type QueueKey, type QueueSource, type RepeatMode } from './playQueue'

export type { QueueEnd }

/** Per device, so a choice outlives the queue, which is never stored. */
export const SHUFFLE_KEY = 'crosstune.listPlayback.shuffle'
export const REPEAT_KEY = 'crosstune.listPlayback.repeat'

/** A move on through the queue (next, a natural end, a jump, a pass over) or back. */
export type QueueStep = 'forward' | 'back'

/** The source that plays and where in it. A source that stops is no longer active. */
export interface ActiveQueue {
  source: QueueSource
  /** The list's name or the tune's title, kept live. */
  name: string
  /** The item the queue is on, or null for an empty source. */
  key: QueueKey | null
  position: number
  count: number
  /** What comes after the current item, as Up Next lists it; see `upcomingKeys`. */
  upcoming: readonly QueueKey[]
  /** The upcoming items that will not play: queued ones that cannot play now, which the queue
   * passes over at their turn, and ones the queue never took. */
  passedOver: ReadonlySet<QueueKey>
  /** What Up Next names each item by; null while the source reads. */
  titles: ReadonlyMap<QueueKey, string> | null
  /** The list item each tune is, by key; empty for a tune and while the source reads. */
  listItems: ReadonlyMap<QueueKey, string>
  /** Always false for a tune. */
  shuffled: boolean
  /** Always off for a tune. */
  repeat: RepeatMode
  canGoNext: boolean
  canGoPrevious: boolean
  /** The player holds the item the queue is on. False while the next one reads, when the
   * engine still holds, or has paused, the item being left. */
  settled: boolean
}

export interface PlaybackQueue {
  active: ActiveQueue | null
  /** Why the last source stopped, which the bar shows with the player closed until `end` or
   * another play. */
  endMessage: string | null
  /** Closes the player and plays the list's playable tunes as a queue, from tune `at` when it
   * can play. Omitting `shuffle` keeps this device's last choice. */
  startList: (listId: string, options?: { shuffle?: boolean; at?: QueueKey }) => Promise<void>
  /** Closes the player and plays the tune page's playable sources in page order, from `at`
   * when it can play. */
  startTune: (tuneId: string, options?: { at?: QueueKey }) => Promise<void>
  /** Plays a queued item now; false when the queue lacks it, so the caller plays it alone. */
  jump: (key: QueueKey) => boolean
  next: () => void
  previous: () => void
  /** Does nothing for a tune. */
  toggleShuffle: () => void
  /** Does nothing for a tune. */
  cycleRepeat: () => void
  /** Stops the source, closing the player if it holds the source's item, and clears
   * `endMessage`. */
  end: (reason: QueueEnd) => void
}

/** Whether a queue of several items plays, so it offers previous, next, and Up Next. A queue
 * of one item plays as one item does. */
export function isMultiItemQueueRunning(active: ActiveQueue | null): active is ActiveQueue {
  return active !== null && active.count > 1
}

/** How analytics names a queue that plays from `source`. */
export function analyticsQueueOf(
  source: QueueSource,
): Extract<AnalyticsQueue, 'playlist' | 'tune'> {
  return source.kind === 'list' ? 'playlist' : 'tune'
}

/** Whether `a` and `b` name the same list or the same tune. */
export function isSameSource(a: QueueSource, b: QueueSource): boolean {
  if (a.kind === 'list') return b.kind === 'list' && a.listId === b.listId
  return b.kind === 'tune' && a.tuneId === b.tuneId
}

/** Told when the player cannot get a recording's audio, so a playing queue passes over it.
 * Outside a playing queue it does nothing. */
export const LoadFailedContext = createContext<(recordingId: string) => void>(() => {})

/** The queue's actions, which never change, and a read of the queue as it is now, for a
 * caller that acts on the queue without showing it, so it does not render on each change. */
export interface PlaybackQueueActions extends Omit<PlaybackQueue, 'active' | 'endMessage'> {
  activeNow: () => ActiveQueue | null
}

// Live outside the provider's file so that file exports only a component, which fast refresh
// requires.
export const PlaybackQueueContext = createContext<PlaybackQueue | null>(null)
export const PlaybackQueueActionsContext = createContext<PlaybackQueueActions | null>(null)

export function usePlaybackQueue(): PlaybackQueue {
  const queue = useContext(PlaybackQueueContext)
  if (!queue) throw new Error('usePlaybackQueue must be used inside PlaybackQueueProvider')
  return queue
}

/** The queue when `source` is the one playing, or null. */
export function useActiveQueueFor(source: QueueSource): ActiveQueue | null {
  const active = usePlaybackQueue().active
  return active && isSameSource(active.source, source) ? active : null
}

/**
 * What a play on a tune page does: start the tune's queue at `item`, or at its first source
 * when called with none. While that tune's queue plays, a play of a queued `item` moves the
 * queue to it instead, ending the current play as skipped. Null where `tuneId` is omitted, so a
 * row outside a tune page plays its item alone, and where no queue is provided.
 */
export function useStartTune(tuneId: string | undefined): ((item?: PlayerItem) => void) | null {
  const queue = useContext(PlaybackQueueActionsContext)
  return useMemo(() => {
    if (!queue || tuneId === undefined) return null
    const source: QueueSource = { kind: 'tune', tuneId }
    return (item) => {
      const at = item ? sourceKey(item) : undefined
      const active = queue.activeNow()
      const running = active !== null && isSameSource(active.source, source)
      if (at === undefined || !running || !queue.jump(at)) void queue.startTune(tuneId, { at })
    }
  }, [queue, tuneId])
}

/**
 * On a tune's page, what a recording or link row's play does: start that tune's queue at the
 * row's item, or move the running queue to it. Null elsewhere, so a row plays its item alone.
 */
export const TuneQueueStartContext = createContext<((item: PlayerItem) => void) | null>(null)

export function useTuneQueueStart(): ((item: PlayerItem) => void) | null {
  return useContext(TuneQueueStartContext)
}
