import { Users } from 'lucide-react'
import { countRecordings } from '../../../text/format'
import { PLAYED_WITH_HEADER, PLAYED_WITH_LINE, playedWithHeadline, rankedRowLabel } from '../copy'
import { STATS_COLOR_VALUES, STATS_TINT_VALUES } from '../measures'
import type { PlayerCount } from '../types'
import { RankedRow } from './RankedRow'
import { StatsCard } from './StatsCard'

const PEOPLE = STATS_COLOR_VALUES.people

/** A name's first letter in a tinted circle, the row's leading mark. */
function Initial({ name }: { name: string }) {
  return (
    <span
      aria-hidden
      className="t-caption text-primary flex size-8 items-center justify-center rounded-full font-semibold"
      style={{ background: STATS_TINT_VALUES.people }}
    >
      {name.charAt(0).toLocaleUpperCase()}
    </span>
  )
}

/**
 * The people on the period's recordings, most recordings first, each with an initial, a bar in
 * the people color, and the count. Render it only when a recording in the period names players.
 */
export function PlayedWith({ players }: { players: readonly PlayerCount[] }) {
  const top = players[0]?.count ?? 0
  return (
    <StatsCard
      icon={Users}
      color="people"
      title={PLAYED_WITH_HEADER}
      headline={players[0] && playedWithHeadline(players[0].name)}
      secondary={PLAYED_WITH_LINE}
    >
      <ul className="-mx-2 flex flex-col">
        {players.map(({ name, count }) => (
          <RankedRow
            key={name}
            mark={<Initial name={name} />}
            name={name}
            value={countRecordings(count)}
            fraction={count / top}
            barColor={PEOPLE}
            label={rankedRowLabel(name, countRecordings(count))}
          />
        ))}
      </ul>
    </StatsCard>
  )
}
