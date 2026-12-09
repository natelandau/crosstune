import {
  DEFAULT_PITCH_CENTS,
  DEFAULT_SPEED_PERCENT,
  ISOLATE_LABEL,
  LOOPS_LABEL,
  MUTE,
  PITCH_BADGE,
  PITCH_LABEL,
  SOLO,
  SPEED_BADGE,
  SPEED_LABEL,
} from './playerToolCopy'

/** A tool at its default, changed from it, or showing the repeating loop in that loop's color slot. */
export type ToolCaptionState = 'default' | 'changed' | { kind: 'loop'; color: string }

export type ToolCaptionResult = { caption: string; state: ToolCaptionState }

// Each names the text under a tool button: the tool's name at its default, otherwise its value.
// Call them so every screen words the same tool state the same way.

export function speedCaption(speedPercent: number): ToolCaptionResult {
  return speedPercent === DEFAULT_SPEED_PERCENT
    ? { caption: SPEED_LABEL, state: 'default' }
    : { caption: SPEED_BADGE(speedPercent), state: 'changed' }
}

export function pitchCaption(pitchCents: number): ToolCaptionResult {
  return pitchCents === DEFAULT_PITCH_CENTS
    ? { caption: PITCH_LABEL, state: 'default' }
    : { caption: PITCH_BADGE(pitchCents), state: 'changed' }
}

export function isolateCaption(isolate: 'off' | 'solo' | 'mute'): ToolCaptionResult {
  return isolate === 'off'
    ? { caption: ISOLATE_LABEL, state: 'default' }
    : { caption: isolate === 'mute' ? MUTE : SOLO, state: 'changed' }
}

/** `repeating` is the loop that repeats, with its color slot, `0` to `5`; null for none. */
export function loopsCaption(repeating: { name: string; color: string } | null): ToolCaptionResult {
  return repeating === null
    ? { caption: LOOPS_LABEL, state: 'default' }
    : { caption: repeating.name, state: { kind: 'loop', color: repeating.color } }
}
