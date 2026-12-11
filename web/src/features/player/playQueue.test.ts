import { describe, expect, it } from 'vitest'
import {
  createQueue,
  cycleRepeat,
  follow,
  jump,
  next,
  previous,
  RESTART_AFTER_MS,
  setShuffled,
  sourceKey,
  upcomingKeys,
  type Queue,
} from './playQueue'
import { seeded } from '../../test/random'

const TUNES = ['a', 'b', 'c', 'd', 'e', 'f', 'g', 'h']

function advance(queue: Queue, steps: number): Queue {
  let at = queue
  for (let i = 0; i < steps; i++) at = next(at, { manual: true, repeat: 'off' }).queue
  return at
}

describe('createQueue', () => {
  it('keeps the first occurrence of a tune listed twice', () => {
    const queue = createQueue(['a', 'b', 'a', 'c', 'b'], { source: 'list', shuffled: false })
    expect(queue.order).toEqual(['a', 'b', 'c'])
    expect(queue.count).toBe(3)
    expect(queue.current).toBe('a')
    expect(queue.position).toBe(1)
  })

  it('shuffles into a permutation of the list', () => {
    const queue = createQueue(TUNES, { source: 'list', shuffled: true, random: seeded(7) })
    expect([...queue.order].sort()).toEqual(TUNES)
    expect(queue.order).not.toEqual(TUNES)
    expect(queue.current).toBe(queue.order[0])
  })

  it('holds nothing for an empty list', () => {
    const queue = createQueue([], { source: 'list', shuffled: false })
    expect(queue.current).toBeNull()
    expect(queue.position).toBe(0)
    expect(next(queue, { manual: true, repeat: 'list' }).ended).toBe(true)
  })
})

describe('previous', () => {
  const second = advance(createQueue(TUNES, { source: 'list', shuffled: false }), 1)

  it('goes back one tune before the restart threshold', () => {
    const result = previous(second, RESTART_AFTER_MS - 100)
    expect(result.restart).toBe(false)
    expect(result.queue.current).toBe('a')
  })

  it('restarts the tune past the threshold', () => {
    const result = previous(second, RESTART_AFTER_MS + 100)
    expect(result.restart).toBe(true)
    expect(result.queue.current).toBe('b')
  })

  it('restarts at the first tune and never wraps', () => {
    const first = createQueue(TUNES, { source: 'list', shuffled: false })
    const result = previous(first, 0)
    expect(result.restart).toBe(true)
    expect(result.queue.current).toBe('a')
  })
})

describe('next', () => {
  const last = advance(createQueue(['a', 'b', 'c'], { source: 'list', shuffled: false }), 2)

  it('ends at the last tune with repeat off, staying on it', () => {
    const result = next(last, { manual: false, repeat: 'off' })
    expect(result.ended).toBe(true)
    expect(result.queue.current).toBe('c')
    expect(result.queue.position).toBe(3)
  })

  it('wraps to the first tune with repeat list', () => {
    const result = next(last, { manual: false, repeat: 'list' })
    expect(result.ended).toBe(false)
    expect(result.queue.current).toBe('a')
    expect(result.queue.position).toBe(1)
  })

  it('replays the tune on a natural end with repeat one', () => {
    const queue = createQueue(['a', 'b'], { source: 'list', shuffled: false })
    const result = next(queue, { manual: false, repeat: 'one' })
    expect(result.ended).toBe(false)
    expect(result.queue.current).toBe('a')
  })

  it('moves on from a manual next with repeat one', () => {
    const queue = createQueue(['a', 'b'], { source: 'list', shuffled: false })
    expect(next(queue, { manual: true, repeat: 'one' }).queue.current).toBe('b')
    expect(next(last, { manual: true, repeat: 'one' }).queue.current).toBe('a')
  })

  it('reshuffles on wrap without opening on the tune that just played', () => {
    for (let seed = 1; seed <= 200; seed++) {
      const random = seeded(seed)
      const queue = advance(
        createQueue(['a', 'b', 'c'], { source: 'list', shuffled: true, random }),
        2,
      )
      const playing = queue.current
      const wrapped = next(queue, { manual: false, repeat: 'list', random }).queue
      expect(wrapped.current).not.toBe(playing)
      expect([...wrapped.order].sort()).toEqual(['a', 'b', 'c'])
      expect(wrapped.position).toBe(1)
    }
  })

  it('moves on from a skip under repeat one and keeps the count', () => {
    const second = advance(createQueue(['a', 'b', 'c'], { source: 'list', shuffled: false }), 1)
    const skipped = next(second, { manual: true, repeat: 'one' })
    expect(skipped.ended).toBe(false)
    expect(skipped.queue.current).toBe('c')
    expect(skipped.queue.position).toBe(3)
    expect(skipped.queue.count).toBe(3)
  })

  it('keeps the count fixed through every move', () => {
    let queue = createQueue(TUNES, { source: 'list', shuffled: true, random: seeded(3) })
    for (let i = 0; i < 20; i++) {
      queue = next(queue, { manual: true, repeat: 'list', random: seeded(i) }).queue
      expect(queue.count).toBe(TUNES.length)
    }
  })
})

describe('cycleRepeat', () => {
  it('goes off, list, one, off', () => {
    expect(cycleRepeat('off')).toBe('list')
    expect(cycleRepeat('list')).toBe('one')
    expect(cycleRepeat('one')).toBe('off')
  })
})

describe('setShuffled', () => {
  it('keeps played tunes and the current one in place when turned on', () => {
    const third = advance(createQueue(TUNES, { source: 'list', shuffled: false }), 2)
    const shuffled = setShuffled(third, true, seeded(11))
    expect(shuffled.shuffled).toBe(true)
    expect(shuffled.order.slice(0, 3)).toEqual(['a', 'b', 'c'])
    expect([...shuffled.order.slice(3)].sort()).toEqual(TUNES.slice(3))
    expect(shuffled.order.slice(3)).not.toEqual(TUNES.slice(3))
    expect(shuffled.current).toBe('c')
    expect(shuffled.position).toBe(3)
  })

  it('resumes list order after the current tune when turned off', () => {
    const shuffled = createQueue(TUNES, { source: 'list', shuffled: true, random: seeded(5) })
    expect(shuffled.order).toEqual(['e', 'c', 'g', 'a', 'd', 'b', 'h', 'f'])
    const unshuffled = setShuffled(advance(shuffled, 2), false)
    expect(unshuffled.order).toEqual(TUNES)
    expect(unshuffled.current).toBe('g')
    expect(unshuffled.position).toBe(7)
    const after = next(unshuffled, { manual: true, repeat: 'off' }).queue
    expect(after.current).toBe('h')
  })

  it('changes nothing when already in that state', () => {
    const queue = createQueue(TUNES, { source: 'list', shuffled: false })
    expect(setShuffled(queue, false)).toBe(queue)
  })
})

describe('jump', () => {
  it('moves to a tune in the queue', () => {
    const queue = jump(createQueue(TUNES, { source: 'list', shuffled: false }), 'e')
    expect(queue?.current).toBe('e')
    expect(queue?.position).toBe(5)
  })

  it('refuses a tune the queue lacks', () => {
    expect(jump(createQueue(TUNES, { source: 'list', shuffled: false }), 'z')).toBeNull()
  })
})

describe('sourceKey', () => {
  it('names a recording or link by kind and id', () => {
    expect(sourceKey({ kind: 'recording', id: 'r1' })).toBe('recording:r1')
    expect(sourceKey({ kind: 'link', id: 'l1' })).toBe('link:l1')
  })
})

describe('tune source', () => {
  const tune = () => createQueue(['r1', 'r2', 'r3'], { source: 'tune', shuffled: true })

  it('never shuffles', () => {
    const queue = tune()
    expect(queue.shuffled).toBe(false)
    expect(queue.order).toEqual(['r1', 'r2', 'r3'])
    expect(setShuffled(queue, true, seeded(1))).toBe(queue)
  })

  it('ends at the last item whatever repeat says', () => {
    const last = advance(tune(), 2)
    expect(next(last, { manual: false, repeat: 'list' }).ended).toBe(true)
    expect(next(last, { manual: false, repeat: 'one' }).ended).toBe(true)
    expect(next(last, { manual: true, repeat: 'list' }).ended).toBe(true)
  })
})

describe('follow with shuffle on', () => {
  const start = () =>
    advance(createQueue(TUNES, { source: 'list', shuffled: true, random: seeded(9) }), 2)

  it('places an added key once, after the current item', () => {
    for (let seed = 1; seed <= 50; seed++) {
      const queue = start()
      const result = follow(queue, [...TUNES, 'z'], seeded(seed))
      expect(result.order.filter((key) => key === 'z')).toHaveLength(1)
      expect(result.order.indexOf('z')).toBeGreaterThan(result.index)
      expect(result.current).toBe(queue.current)
      expect(result.order.filter((key) => key !== 'z')).toEqual(queue.order)
    }
  })

  it('never plays a removed key', () => {
    const queue = start()
    const removed = queue.order[queue.index + 2]!
    let at = follow(
      queue,
      TUNES.filter((key) => key !== removed),
    )
    const played: (string | null)[] = []
    while (at.index + 1 < at.count) {
      at = next(at, { manual: true, repeat: 'off' }).queue
      played.push(at.current)
    }
    expect(played).not.toContain(removed)
    expect(played).toHaveLength(queue.count - 1 - queue.index - 1)
  })

  it('changes nothing for a reorder', () => {
    const queue = start()
    const result = follow(queue, [...TUNES].reverse())
    expect(result.order).toEqual(queue.order)
    expect(result.current).toBe(queue.current)
  })

  it('reshuffles at the end of repeat list without starting on the last key', () => {
    for (let seed = 1; seed <= 100; seed++) {
      const random = seeded(seed)
      const queue = follow(
        advance(createQueue(['a', 'b', 'c'], { source: 'list', shuffled: true, random }), 2),
        ['a', 'b', 'c', 'd'],
        random,
      )
      const last = advance(queue, queue.count - 1 - queue.index)
      const wrapped = next(last, { manual: false, repeat: 'list', random }).queue
      expect(wrapped.current).not.toBe(last.current)
      expect(wrapped.count).toBe(4)
    }
  })
})

describe('a current item the source removed', () => {
  const removedCurrent = (shuffled: boolean, random = seeded(4)) => {
    const queue = advance(createQueue(TUNES, { source: 'list', shuffled, random }), 2)
    const gone = queue.current!
    return {
      gone,
      queue: follow(
        queue,
        TUNES.filter((key) => key !== gone),
        random,
      ),
    }
  }

  it('moves on at a natural end under repeat one', () => {
    const { gone, queue } = removedCurrent(false)
    const moved = next(queue, { manual: false, repeat: 'one' })
    expect(moved.queue.current).not.toBe(gone)
    expect(moved.queue.count).toBe(TUNES.length - 1)
  })

  it('ignores a jump to itself', () => {
    const { gone, queue } = removedCurrent(false)
    expect(jump(queue, gone)).toBe(queue)
  })

  it.each([false, true])('leaves the count when playback moves on, shuffled %s', (shuffled) => {
    const { gone, queue } = removedCurrent(shuffled)
    expect(queue.count).toBe(TUNES.length)
    const moved = next(queue, { manual: true, repeat: 'off' }).queue
    expect(moved.count).toBe(TUNES.length - 1)
    expect(moved.order).not.toContain(gone)
  })

  it('stays out of the queue after shuffling is switched', () => {
    for (const on of [true, false]) {
      const { gone, queue } = removedCurrent(!on, seeded(6))
      const switched = setShuffled(queue, on, seeded(8))
      expect(switched.current).toBe(gone)
      const moved = next(switched, { manual: true, repeat: 'off' }).queue
      expect(moved.order).not.toContain(gone)
      expect(moved.count).toBe(TUNES.length - 1)
    }
  })

  it('is not reshuffled onto at a repeat list wrap', () => {
    for (let seed = 1; seed <= 50; seed++) {
      const random = seeded(seed)
      const { gone, queue } = removedCurrent(true, random)
      const last = advance(queue, queue.count - 1 - queue.index)
      const wrapped = next(last, { manual: false, repeat: 'list', random }).queue
      expect(wrapped.order).not.toContain(gone)
      expect(wrapped.count).toBe(TUNES.length - 1)
    }
  })
})

describe('a removed current item that is last, at the wrap', () => {
  const cases = [
    { manual: true, repeat: 'list' },
    { manual: false, repeat: 'list' },
    { manual: false, repeat: 'one' },
  ] as const

  it.each(
    cases.flatMap((moveCase) => [false, true].map((shuffled) => ({ ...moveCase, shuffled }))),
  )(
    'wraps without it: manual $manual, repeat $repeat, shuffled $shuffled',
    ({ manual, repeat, shuffled }) => {
      for (let seed = 1; seed <= 50; seed++) {
        const random = seeded(seed)
        const full = createQueue(TUNES, { source: 'list', shuffled, random })
        const gone = full.order.at(-1)!
        const last = jump(full, gone)!
        const queue = follow(
          last,
          TUNES.filter((key) => key !== gone),
          random,
        )
        expect(queue.current).toBe(gone)
        const wrapped = next(queue, { manual, repeat, random }).queue
        expect(wrapped.order).not.toContain(gone)
        expect(wrapped.count).toBe(TUNES.length - 1)
        expect(wrapped.current).not.toBe(gone)
        expect(wrapped.position).toBe(1)
      }
    },
  )
})

describe('follow adding a key while current is last in the shuffled order', () => {
  it('lands the key after current, once', () => {
    for (let seed = 1; seed <= 50; seed++) {
      const queue = advance(
        createQueue(TUNES, { source: 'list', shuffled: true, random: seeded(2) }),
        TUNES.length - 1,
      )
      const result = follow(queue, [...TUNES, 'z'], seeded(seed))
      expect(result.order.filter((key) => key === 'z')).toHaveLength(1)
      expect(result.order.indexOf('z')).toBe(result.index + 1)
    }
  })
})

describe('upcomingKeys', () => {
  // The source shows x, which could not play and was never queued.
  const source = ['a', 'b', 'x', 'c']
  const queue = jump(createQueue(['a', 'b', 'c'], { source: 'list', shuffled: false }), 'b')!

  it.each([
    ['the source order from the current item, unqueued items too', queue, source, ['x', 'c']],
    ['the play order before the source is read', queue, null, ['c']],
    [
      'the play order while shuffled',
      setShuffled(queue, true, seeded(3)),
      source,
      setShuffled(queue, true, seeded(3)).order.slice(2),
    ],
    [
      'the source order after the item before a removed current one',
      follow(queue, ['a', 'c']),
      ['a', 'x', 'c'],
      ['x', 'c'],
    ],
  ])('lists %s', (_, at, keys, expected) => {
    expect(upcomingKeys(at, keys)).toEqual(expected)
  })
})
