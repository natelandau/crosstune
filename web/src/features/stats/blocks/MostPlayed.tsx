import { Play } from 'lucide-react'
import { KeyPill } from '../../../ui/KeyPill'
import { statsTunePath } from '../../settings/settingsPaths'
import { formatTimePlaying, MOST_PLAYED_HEADER, MOST_PLAYED_LINE, rankedRowLabel } from '../copy'
import { STATS_COLOR_VALUES } from '../measures'
import type { StatsTune, TunePlayingTime } from '../types'
import { RankedRow } from './RankedRow'
import { StatsCard } from './StatsCard'

/**
 * The tunes with the most time playing recordings in the period, each with its key chip, a bar
 * in the time-playing color, and the time. A row opens the tune. Render it only when the period
 * has a most played tune.
 */
export function MostPlayed({
  tunes,
  tunesById,
}: {
  tunes: readonly TunePlayingTime[]
  tunesById: ReadonlyMap<string, StatsTune>
}) {
  const top = tunes[0]?.ms ?? 0
  return (
    <StatsCard
      icon={Play}
      color="time_playing"
      title={MOST_PLAYED_HEADER}
      headline={tunesById.get(tunes[0]?.tune_id ?? '')?.title}
      secondary={MOST_PLAYED_LINE}
    >
      <ul className="-mx-2 flex flex-col">
        {tunes.map(({ tune_id, ms }) => {
          const tune = tunesById.get(tune_id)
          const title = tune?.title ?? ''
          const time = formatTimePlaying(ms)
          return (
            <RankedRow
              key={tune_id}
              mark={tune?.key ? <KeyPill value={tune.key} compact /> : undefined}
              name={title}
              value={time}
              fraction={ms / top}
              barColor={STATS_COLOR_VALUES.time_playing}
              action={{ to: statsTunePath(tune_id) }}
              label={rankedRowLabel(title, time)}
            />
          )
        })}
      </ul>
    </StatsCard>
  )
}
