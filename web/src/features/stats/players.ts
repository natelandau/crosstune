import { foldText } from '../../text/fold'
import { compareText, groupByFold, heldSpelling } from '../../text/spelling'
import type { PlayerCount, StatsRecording } from './types'

const MAX_PLAYERS = 5
const NAME_BREAK = /[,;\r\n]/
// A joining word splits only with whitespace on both sides, so "Anderson" and "AC/DC" stay whole.
// The lookahead leaves the trailing whitespace for the next match, so "Ada & & Ben" splits twice.
const NAME_JOINER = /\s+(?:and|&|\+|\/)(?=\s)/i

/**
 * The names in a recording's free-text players field, trimmed, in the order written. Call it to
 * read who played on a recording the way the Played with card counts them.
 */
export function playerNames(text: string): string[] {
  return text
    .split(NAME_BREAK)
    .flatMap((part) => ` ${part} `.split(NAME_JOINER))
    .flatMap((name) => heldSpelling(name) ?? [])
}

/**
 * The five names on the most recordings, ties by name in UTF-16 code unit order. Names the
 * catalog filter calls the same merge and show their most common spelling; a name counts once
 * per recording.
 */
export function playerCounts(recordings: readonly StatsRecording[]): PlayerCount[] {
  const mentions = recordings.flatMap((recording) => {
    const seen = new Set<string>()
    return playerNames(recording.players ?? '').filter((name) => {
      const key = foldText(name)
      if (seen.has(key)) return false
      seen.add(key)
      return true
    })
  })
  return groupByFold(mentions, (name) => name)
    .map(({ shown, members }) => ({ name: shown, count: members.length }))
    .sort((a, b) => b.count - a.count || compareText(a.name, b.name))
    .slice(0, MAX_PLAYERS)
}
