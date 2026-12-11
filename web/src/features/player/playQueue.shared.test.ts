import { expect } from 'vitest'
import { describeSharedCases, loadSharedCases } from '../../test/sharedCases'
import {
  createQueue,
  cycleRepeat,
  follow,
  jump,
  next,
  previous,
  type Queue,
  type RepeatMode,
} from './playQueue'

type Step =
  | { op: 'start'; at?: string }
  | { op: 'next' | 'ended' | 'cycleRepeat' | 'endedByEmbed' }
  | { op: 'previous'; elapsedMs: number }
  | { op: 'jump'; to: string }
  | { op: 'follow'; items: string[] }

type Input = {
  source: 'list' | 'tune'
  items: string[]
  repeat: RepeatMode
  steps: Step[]
}

type State = { current: string | null; position: number; count: number; ended: boolean }
type Expected = { after: (State & { restart?: boolean })[] }

const cases = loadSharedCases<Input, Expected>(
  import.meta.glob('../../../../fixtures/play-queue/*.json', { eager: true, import: 'default' }),
  'web',
)

describeSharedCases('play queue shared cases', cases, 22, ({ input, expected }) => {
  let queue: Queue = createQueue(input.items, { source: input.source, shuffled: false })
  let repeat = input.repeat
  const actual: (State & { restart?: boolean })[] = []

  for (const step of input.steps) {
    let ended = false
    let restart: boolean | undefined
    switch (step.op) {
      case 'start': {
        const started = step.at === undefined ? queue : jump(queue, step.at)
        if (started === null) throw new Error(`start at ${step.at} is not in ${input.items}`)
        queue = started
        break
      }
      case 'next':
      case 'ended': {
        const moved = next(queue, { manual: step.op === 'next', repeat })
        queue = moved.queue
        ended = moved.ended
        break
      }
      case 'previous': {
        const back = previous(queue, step.elapsedMs)
        queue = back.queue
        restart = back.restart
        break
      }
      case 'jump': {
        const jumped = jump(queue, step.to)
        if (jumped === null) throw new Error(`jump to ${step.to} is not in the queue`)
        queue = jumped
        break
      }
      case 'follow':
        queue = follow(queue, step.items)
        break
      case 'cycleRepeat':
        // A tune source has no repeat control, so it stays off.
        if (input.source === 'list') repeat = cycleRepeat(repeat)
        break
      case 'endedByEmbed':
        // An embed never reports an ended item, so the queue is untouched.
        break
    }
    actual.push({
      current: queue.current,
      position: queue.position,
      count: queue.count,
      ended,
      ...(restart ? { restart } : {}),
    })
  }

  expect(actual).toEqual(
    expected.after.map(({ restart, ...state }) => ({
      ...state,
      ...(restart ? { restart } : {}),
    })),
  )
})
