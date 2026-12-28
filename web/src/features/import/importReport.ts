import type { ImportReader, ImportReadFailure, ImportSource } from '../../usage/events'
import type { FoundTune } from './foundTune'
import type { SheetStop } from './google/googleSheets'
import { ImportReadError, NoTunesError } from './importReadError'
import type { AITextOutcome, NotSentReason } from './readWithoutAI'
import type { PlaylistRead } from './sources/readPlaylist'
import type { AIReadResult } from './sources/readWithAI'
import type { ReadingBlock } from './sources/useAllowance'
import { ReaderLoadError } from './table/loadReader'

/**
 * Name what the rules read a list as, for analytics. Call it before the titles of links are looked
 * up, as a list of links has none of its own.
 */
export function readerOfList(tunes: readonly FoundTune[]): ImportReader {
  const isLinks = tunes.length > 0 && tunes.every(({ title, links }) => !title && links.length > 0)
  return isLinks ? 'links' : 'plain'
}

const BLOCK_FAILURES: Readonly<Record<ReadingBlock, ImportReadFailure>> = {
  free: 'free_limit',
  day: 'daily_limit',
  month: 'monthly_limit',
  unavailable: 'not_configured',
}

/** Name why photos cannot be read now, for analytics. */
export function failureOfBlock(block: ReadingBlock): ImportReadFailure {
  return BLOCK_FAILURES[block]
}

/** Null for a list that the person kept from AI, or that needs none. */
const NOT_SENT_FAILURES: Readonly<Record<NotSentReason, ImportReadFailure | null>> = {
  not_needed: null,
  not_now: null,
  offline: 'offline',
  too_long: 'unreadable_file',
  reads_unknown: 'other',
  no_reads_left: 'free_limit',
  reading_off: 'not_configured',
}

/** Name why AI gave no tunes for a photo or a list, for analytics, or null when nothing failed. */
export function failureOfAI(outcome: AITextOutcome | AIReadResult): ImportReadFailure | null {
  if (typeof outcome === 'string') return NOT_SENT_FAILURES[outcome]
  switch (outcome.kind) {
    case 'ok':
      return outcome.tunes.length === 0 ? 'unreadable_file' : null
    case 'not_allowed':
      return null
    case 'unusable':
      return outcome.isRefused ? 'refused' : 'other'
    case 'limit':
      return failureOfBlock(outcome.limit)
    case 'unavailable':
      return failureOfBlock('unavailable')
    case 'offline':
      return 'offline'
    case 'failed':
      return outcome.cause ?? 'other'
  }
}

/** A list in text that AI gave no tunes for, as the rules then read it. */
interface ListByRules {
  source: ImportSource
  hasTunes: boolean
  /** Whether the person turned AI off on this device. */
  isTurnedOff: boolean
  /** True for an answer that AI gave to an earlier read of the same text. */
  isKnownAnswer: boolean
}

/**
 * Name the one reason why a list was not read, for analytics, or null when nothing failed. What
 * kept AI from it comes before a file with no tunes.
 */
export function failureOfList(
  outcome: AITextOutcome,
  { source, hasTunes, isTurnedOff, isKnownAnswer }: ListByRules,
): ImportReadFailure | null {
  const failure = isTurnedOff || isKnownAnswer ? null : failureOfAI(outcome)
  return failure ?? (source === 'file' && !hasTunes ? 'unreadable_file' : null)
}

/** Name why a playlist was not read to its end, for analytics, or null when it was. */
export function failureOfPlaylist({
  stop,
  cause,
}: Pick<PlaylistRead, 'stop' | 'cause'>): ImportReadFailure | null {
  switch (stop) {
    case null:
      return null
    case 'not_found':
      return 'private_playlist'
    case 'too_slow':
      return 'timed_out'
    case 'unavailable':
      return 'not_configured'
    case 'offline':
      return 'offline'
    case 'failed':
      return cause ?? 'other'
  }
}

/** Name why no Google sheet was read, for analytics, or null when the person left. */
export function failureOfSheet(stop: SheetStop, isOnline: boolean): ImportReadFailure | null {
  switch (stop.kind) {
    case 'cancelled':
      return null
    case 'refused':
      return 'refused'
    case 'too_large':
    case 'no_tunes':
      return 'unreadable_file'
    case 'blocked':
      return 'other'
    case 'unavailable':
      return isOnline ? (stop.cause ?? 'other') : 'offline'
  }
}

/**
 * Name why this device did not read a file or a text, for analytics. `error` is the one that is
 * shown to the person, with what went wrong as its cause.
 */
export function failureOfDeviceRead(error: unknown, isOnline: boolean): ImportReadFailure {
  if (error instanceof NoTunesError) return 'unreadable_file'
  const cause = error instanceof Error ? error.cause : null
  if (cause instanceof ReaderLoadError) return isOnline ? 'other' : 'offline'
  const isUnreadable = cause instanceof ImportReadError || cause instanceof DOMException
  return isUnreadable ? 'unreadable_file' : 'other'
}
