import type { PlayerItem } from '../../domain/playerItem'

/** What a playing list does when an item ends. */
export type RepeatMode = 'off' | 'list' | 'one'

/** Past this far into an item, previous restarts it rather than going back. */
export const RESTART_AFTER_MS = 3000

/** Where a queue's items come from: a list's tunes or one tune's recordings and links. */
export type QueueSource = { kind: 'list'; listId: string } | { kind: 'tune'; tuneId: string }

/** Whether a source of `kind` offers Shuffle and Repeat. A tune plays through once, in page
 * order. */
export function hasShuffleAndRepeat(kind: QueueSource['kind']): boolean {
  return kind === 'list'
}

/** One item in a queue. A list's key is the tune id; a tune's is `recording:<id>` or `link:<id>`. */
export type QueueKey = string

/** The key of a recording or link in a tune's queue. */
export function sourceKey(item: PlayerItem): QueueKey {
  return `${item.kind}:${item.id}`
}

/** The recording or link a tune queue's `key` names, or null for a key of another shape. */
export function itemOfSourceKey(key: QueueKey): PlayerItem | null {
  const [kind, ...rest] = key.split(':')
  const id = rest.join(':')
  return (kind === 'recording' || kind === 'link') && id ? { kind, id } : null
}

/**
 * The order a source's items play in and where playback is in it. It holds keys only, each at
 * most once; what each key plays is the caller's concern. Every move returns a new queue.
 */
export interface Queue {
  readonly source: QueueSource['kind']
  /** The keys in source order, for returning to it from a shuffle. */
  readonly listOrder: readonly QueueKey[]
  /** The keys in play order. */
  readonly order: readonly QueueKey[]
  readonly index: number
  readonly shuffled: boolean
  /** True when the source dropped the current item. It keeps its place, and counts, until playback moves on. */
  readonly currentRemoved: boolean
  /** The item that is playing, or null for an empty queue. */
  readonly current: QueueKey | null
  /** The current item's place in the play order, counting from 1. Zero for an empty queue. */
  readonly position: number
  readonly count: number
}

function build(
  source: Queue['source'],
  listOrder: readonly QueueKey[],
  order: readonly QueueKey[],
  index: number,
  shuffled: boolean,
  currentRemoved = false,
): Queue {
  return {
    source,
    listOrder,
    order,
    index,
    shuffled,
    currentRemoved,
    current: order[index] ?? null,
    position: order.length === 0 ? 0 : index + 1,
    count: order.length,
  }
}

/** The queue at `index` of its play order, first dropping a removed current item it leaves. */
function moveTo(queue: Queue, index: number): Queue {
  if (!queue.currentRemoved) {
    return build(queue.source, queue.listOrder, queue.order, index, queue.shuffled)
  }
  const gone = queue.order[queue.index]!
  return build(
    queue.source,
    queue.listOrder.filter((key) => key !== gone),
    queue.order.filter((key) => key !== gone),
    index > queue.index ? index - 1 : index,
    queue.shuffled,
  )
}

/**
 * A Fisher-Yates shuffle. With `avoidingFirst`, two or more tunes never open with that tune;
 * it swaps into a random later slot, so the result takes a bounded number of draws.
 */
function shuffle(ids: readonly string[], random: () => number, avoidingFirst?: string): string[] {
  const out = [...ids]
  for (let i = out.length - 1; i > 0; i--) {
    const j = Math.floor(random() * (i + 1))
    ;[out[i], out[j]] = [out[j]!, out[i]!]
  }
  if (avoidingFirst !== undefined && out.length > 1 && out[0] === avoidingFirst) {
    const j = 1 + Math.floor(random() * (out.length - 1))
    ;[out[0], out[j]] = [out[j]!, out[0]!]
  }
  return out
}

/**
 * A queue over `keys`. A key listed twice plays once, where it first appears. A shuffled
 * queue opens on whichever key the shuffle puts first. A tune source never shuffles.
 */
export function createQueue(
  keys: readonly QueueKey[],
  {
    source,
    shuffled,
    random = Math.random,
  }: { source: QueueSource['kind']; shuffled: boolean; random?: () => number },
): Queue {
  const listOrder = [...new Set(keys)]
  const shuffles = shuffled && hasShuffleAndRepeat(source)
  return build(source, listOrder, shuffles ? shuffle(listOrder, random) : listOrder, 0, shuffles)
}

/** The repeat `queue` plays with when the person chose `repeat`: always off for a tune. */
export function repeatFor(queue: Queue, repeat: RepeatMode): RepeatMode {
  return hasShuffleAndRepeat(queue.source) ? repeat : 'off'
}

/** Whether next from `queue` goes on to an item rather than ending the queue. */
export function hasNext(queue: Queue, repeat: RepeatMode): boolean {
  return queue.position < queue.count || repeatFor(queue, repeat) !== 'off'
}

/**
 * The queue after an item ends on its own (`manual` false) or is skipped. A natural end with
 * repeat one replays; a skip leaves the item, so it moves on as repeat list does. At the end
 * with repeat off the queue stays on its last item and reports `ended`. Wrapping a shuffled
 * queue reshuffles it. A tune source treats repeat as off.
 */
export function next(
  queue: Queue,
  {
    manual,
    repeat,
    random = Math.random,
  }: { manual: boolean; repeat: RepeatMode; random?: () => number },
): { queue: Queue; ended: boolean } {
  if (queue.count === 0) return { queue, ended: true }
  const effectiveRepeat = repeatFor(queue, repeat)
  if (!manual && effectiveRepeat === 'one' && !queue.currentRemoved) return { queue, ended: false }
  if (queue.index + 1 < queue.count) {
    return { queue: moveTo(queue, queue.index + 1), ended: false }
  }
  if (effectiveRepeat === 'off') return { queue, ended: true }
  const gone = queue.currentRemoved ? queue.current : null
  const order = queue.order.filter((key) => key !== gone)
  const listOrder = queue.listOrder.filter((key) => key !== gone)
  const wrapped = queue.shuffled ? shuffle(order, random, queue.current ?? undefined) : order
  return { queue: build(queue.source, listOrder, wrapped, 0, queue.shuffled), ended: false }
}

/**
 * Back one item, or `restart` the current one once it has played past `RESTART_AFTER_MS` or
 * when it is the first. Never wraps.
 */
export function previous(queue: Queue, elapsedMs: number): { queue: Queue; restart: boolean } {
  if (elapsedMs > RESTART_AFTER_MS || queue.index === 0) return { queue, restart: true }
  return { queue: moveTo(queue, queue.index - 1), restart: false }
}

/**
 * Shuffling keeps the items already played and the current one where they are and shuffles
 * only those still to come. Unshuffling returns to source order from the current item. A tune
 * source stays as it is.
 */
export function setShuffled(queue: Queue, on: boolean, random: () => number = Math.random): Queue {
  if (!hasShuffleAndRepeat(queue.source) || on === queue.shuffled) return queue
  if (on) {
    const ahead = queue.index + 1
    const order = [...queue.order.slice(0, ahead), ...shuffle(queue.order.slice(ahead), random)]
    return build(queue.source, queue.listOrder, order, queue.index, true, queue.currentRemoved)
  }
  const index = queue.current === null ? 0 : queue.listOrder.indexOf(queue.current)
  return build(
    queue.source,
    queue.listOrder,
    queue.listOrder,
    Math.max(index, 0),
    false,
    queue.currentRemoved,
  )
}

/**
 * The queue moved to `key`, or null when the queue lacks it. Jumping to a removed current
 * item changes nothing: it is leaving, not a place to go.
 */
export function jump(queue: Queue, key: QueueKey): Queue | null {
  if (queue.currentRemoved && key === queue.current) return queue
  const index = queue.order.indexOf(key)
  return index === -1 ? null : moveTo(queue, index)
}

/** `keys` with `key` placed after the last of `before` that `keys` still holds, else first. */
function insertAfterSurvivor(
  keys: readonly QueueKey[],
  key: QueueKey,
  before: readonly QueueKey[],
): QueueKey[] {
  const survivor = before.findLast((candidate) => keys.includes(candidate))
  const at = survivor === undefined ? 0 : keys.indexOf(survivor) + 1
  return [...keys.slice(0, at), key, ...keys.slice(at)]
}

/**
 * The queue after its source changed to `keys`. The current item keeps its key. With shuffle
 * off the order becomes `keys`. With shuffle on, added keys land in random places after the
 * current item, removed keys leave, and a reorder changes nothing. A removed current item
 * stays, counted, in its old place until playback moves on; next then goes to the first key
 * after that place that still exists.
 */
export function follow(
  queue: Queue,
  keys: readonly QueueKey[],
  random: () => number = Math.random,
): Queue {
  const latest = [...new Set(keys)]
  const current = queue.current
  if (current === null) {
    return createQueue(latest, { source: queue.source, shuffled: queue.shuffled, random })
  }
  const kept = new Set(latest)
  const currentRemoved = !kept.has(current)
  const listOrder = currentRemoved
    ? insertAfterSurvivor(
        latest,
        current,
        queue.listOrder.slice(0, queue.listOrder.indexOf(current)),
      )
    : latest
  if (!queue.shuffled) {
    return build(
      queue.source,
      listOrder,
      listOrder,
      listOrder.indexOf(current),
      false,
      currentRemoved,
    )
  }
  const known = new Set(queue.order)
  const order = queue.order.filter((key) => kept.has(key) || key === current)
  const index = order.indexOf(current)
  for (const key of latest) {
    if (known.has(key)) continue
    const place = index + 1 + Math.floor(random() * (order.length - index))
    order.splice(place, 0, key)
  }
  return build(queue.source, listOrder, order, index, true, currentRemoved)
}

/**
 * What comes after the current item, as Up Next lists it. Shuffled, the play order. Otherwise
 * the source's own order, `sourceKeys`, from the current item on, which also holds the items
 * the queue never took because they could not play; the play order until the source is read.
 */
export function upcomingKeys(queue: Queue, sourceKeys: readonly QueueKey[] | null): QueueKey[] {
  const played = queue.order.slice(queue.index + 1)
  if (queue.shuffled || sourceKeys === null) return played
  if (queue.current === null) return played
  const current = sourceKeys.indexOf(queue.current)
  // A removed current item is gone from the source: start after the item before it.
  const before = queue.listOrder.slice(0, queue.listOrder.indexOf(queue.current))
  const survivor = before.findLast((key) => sourceKeys.includes(key))
  const from =
    current >= 0 ? current + 1 : survivor === undefined ? 0 : sourceKeys.indexOf(survivor) + 1
  return sourceKeys.slice(from)
}

/** Off, then repeat the list, then repeat the tune, then off again. */
export function cycleRepeat(mode: RepeatMode): RepeatMode {
  return mode === 'off' ? 'list' : mode === 'list' ? 'one' : 'off'
}
