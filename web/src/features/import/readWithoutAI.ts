import type { AIReadResult } from './sources/readWithAI'

/** Why a list in text was not sent to AI. */
export type NotSentReason =
  'not_needed' | 'not_now' | 'offline' | 'too_long' | 'reads_unknown' | 'no_reads_left'

/** What happened to a list in text: why it was not sent to AI, or what its read gave. */
export type AITextOutcome = NotSentReason | Exclude<AIReadResult, { kind: 'not_allowed' }>

/** Whether the same list can go to AI again: AI gave no answer, for a reason that can end. */
export function canTryAIAgain(outcome: AITextOutcome): boolean {
  if (typeof outcome === 'string') return outcome === 'offline' || outcome === 'reads_unknown'
  // An answer with no tunes was paid for too, and free reads that are used never come back.
  return outcome.kind === 'limit' ? outcome.limit !== 'free' : outcome.kind !== 'ok'
}

/** Whether the rules read a list that AI should have read, for a reason the person did not choose. */
export function isReadWithoutAI(
  outcome: AITextOutcome,
  { isTurnedOff }: { isTurnedOff: boolean },
): boolean {
  if (isTurnedOff || outcome === 'not_needed' || outcome === 'not_now') return false
  return typeof outcome === 'string' || outcome.kind !== 'ok' || outcome.tunes.length === 0
}
