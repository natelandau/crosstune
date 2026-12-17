import { distinctNames } from '../../text/names'
import { compareText, groupByFold } from '../../text/spelling'
import type { PlayerCount, StatsRecording } from './types'

const MAX_PLAYERS = 5

/**
 * The five names on the most recordings, ties by name in UTF-16 code unit order. Names the
 * catalog filter calls the same merge and show their most common spelling; a name counts once
 * per recording.
 */
export function playerCounts(recordings: readonly StatsRecording[]): PlayerCount[] {
  const mentions = recordings.flatMap((recording) => distinctNames(recording.player_names ?? []))
  return groupByFold(mentions, (name) => name)
    .map(({ shown, members }) => ({ name: shown, count: members.length }))
    .sort((a, b) => b.count - a.count || compareText(a.name, b.name))
    .slice(0, MAX_PLAYERS)
}
