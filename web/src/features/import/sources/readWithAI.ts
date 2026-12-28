import type { AIFoundTune, ReadRequest } from '../../../api/types'
import type { AIReadOutcome, SyncEngine } from '../../../sync/types'
import { foundTune, type FoundTune } from '../foundTune'
import { readCell } from '../table/cells'
import { waitFor } from './waitFor'

/** The most waits for a busy server before a read counts as failed. */
const MOST_WAITS = 3
const DEFAULT_WAIT_SECONDS = 5
const LONGEST_WAIT_SECONDS = 60

/**
 * An AI read that has ended. `not_allowed` was not sent, or not sent again, and neither was one
 * that failed with the cause `unreadable_file`: the browser could not read the photo.
 */
export type AIReadResult =
  | Exclude<AIReadOutcome, { kind: 'wait' }>
  | { kind: 'failed'; cause: 'unreadable_file' }
  | { kind: 'not_allowed' }

/** Whether AI answered, so the read is spent, also when the answer gave nothing. */
export function isAnswered(result: AIReadResult | undefined): boolean {
  return result?.kind === 'ok' || result?.kind === 'unusable'
}

/**
 * Send one read, and send it again only when the server was too busy to start it. Any other read
 * can have been counted, so it is never repeated here.
 *
 * @param isAllowed - Asked before every send, as the answer stored on this device can change while
 *   the read waits: by the person, or by a sync that brings the answer of another device.
 * @param refusal - Aborts when the person says no to this read. A request under way goes on, as it
 *   can count, but none is sent after it.
 */
export async function readWithAI(
  request: ReadRequest,
  {
    send,
    isAllowed,
    signal,
    refusal,
  }: {
    send: SyncEngine['readTunes']
    isAllowed: () => Promise<boolean>
    signal: AbortSignal
    refusal: AbortSignal
  },
): Promise<AIReadResult> {
  let waits = 0
  while (!signal.aborted) {
    if (!(await isAllowed()) || refusal.aborted) return { kind: 'not_allowed' }
    if (signal.aborted) break
    const outcome = await send(request, signal)
    if (outcome.kind !== 'wait') return outcome
    const seconds = outcome.waitSeconds ?? DEFAULT_WAIT_SECONDS
    if (waits === MOST_WAITS || seconds > LONGEST_WAIT_SECONDS) break
    waits += 1
    await waitFor(seconds * 1000, signal, refusal)
  }
  return { kind: 'failed' }
}

/** Make a found tune from one that AI read, with its title exactly as it was given. */
export function foundOnPage(tune: AIFoundTune, page: number | null): FoundTune {
  return foundTune(tune.title, {
    key: tune.key,
    modes: tune.modes,
    // A tuning can be a mark for "not known", or have Markdown marks.
    looseTuning: (tune.tuning && readCell(tune.tuning).text) || null,
    status: tune.status,
    genre: tune.genre,
    tuneType: tune.tune_type,
    learnedFromNames: tune.learned_from_names,
    performer: tune.performer,
    links: tune.url ? [{ url: tune.url, title: null }] : [],
    hardToRead: tune.hard_to_read,
    page,
    position: tune.position,
    source: tune.title,
    notImported: tune.not_imported,
  })
}
