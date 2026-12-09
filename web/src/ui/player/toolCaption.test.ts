import { describe, expect, it } from 'vitest'
import cases from '../../../../fixtures/player/tool-captions.json'
import {
  isolateCaption,
  loopsCaption,
  pitchCaption,
  speedCaption,
  type ToolCaptionResult,
} from './toolCaption'

type Case = {
  tool: 'speed' | 'pitch' | 'isolate' | 'loops'
  speedPercent: number
  pitchCents: number
  isolate: 'off' | 'solo' | 'mute'
  repeatingLoopName: string | null
  expect: { caption: string; state: 'default' | 'changed' | 'loop' }
}

const CAPTION_OF: Record<Case['tool'], (input: Case) => ToolCaptionResult> = {
  speed: (input) => speedCaption(input.speedPercent),
  pitch: (input) => pitchCaption(input.pitchCents),
  isolate: (input) => isolateCaption(input.isolate),
  loops: (input) =>
    loopsCaption(
      input.repeatingLoopName === null ? null : { name: input.repeatingLoopName, color: '0' },
    ),
}

/** The fixture's flat state, which leaves the loop's color out. */
const flat = ({ caption, state }: ToolCaptionResult) => ({
  caption,
  state: typeof state === 'string' ? state : state.kind,
})

describe('tool captions', () => {
  it.each(cases as Case[])(
    '$tool at $speedPercent%, $pitchCents, $isolate, loop $repeatingLoopName',
    (input) => {
      expect(flat(CAPTION_OF[input.tool](input))).toEqual(input.expect)
    },
  )
})
