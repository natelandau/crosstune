import { Play } from 'lucide-react'
import { useState } from 'react'
import { SegmentedChoice } from '../../../ui/SegmentedChoice'
import { useResetOnChange } from '../../../ui/useResetOnChange'
import { statsTunePath } from '../../settings/settingsPaths'
import {
  countPlays,
  formatTimePlaying,
  MOST_PLAYED_HEADER,
  MOST_PLAYED_LINE,
  MOST_PLAYED_PLAYS,
  MOST_PLAYED_PLAYS_LINE,
  MOST_PLAYED_RANKING_LABEL,
  MOST_PLAYED_TIME,
  rankedRowLabel,
} from '../copy'
import { STATS_COLOR_VALUES } from '../measures'
import { periodKey } from '../period'
import type { Period, StatsTune, TunePlayCount, TunePlayingTime } from '../types'
import { RankedRow } from './RankedRow'
import { StatsCard } from './StatsCard'
import { tuneKeyMark } from './tuneKeyMark'

type Ranking = 'plays' | 'time'

const RANKINGS = [
  { id: 'plays', label: MOST_PLAYED_PLAYS },
  { id: 'time', label: MOST_PLAYED_TIME },
] as const satisfies readonly { id: Ranking; label: string }[]

/** One ranked tune as a row shows it: the value as text, and the number its bar scales by. */
interface RankedTune {
  tune_id: string
  amount: number
  value: string
}

/**
 * The tunes played most in the period, ranked by plays or, with the header's switch, by time
 * playing recordings. Each row has its key chip, a bar in the time-playing color, and the value,
 * and opens the tune. Switching moves the bars to their new lengths. Each new period opens on
 * Plays. With rows in only one ranking, the card shows that ranking alone and no switch. Render
 * it only when either ranking has a row.
 */
export function MostPlayed({
  byPlays,
  byTime,
  tunesById,
  period,
}: {
  byPlays: readonly TunePlayCount[]
  byTime: readonly TunePlayingTime[]
  tunesById: ReadonlyMap<string, StatsTune>
  period: Period
}) {
  const [chosen, setChosen] = useState<Ranking>('plays')
  useResetOnChange(periodKey(period), () => setChosen('plays'))
  const hasBoth = byPlays.length > 0 && byTime.length > 0
  const ranking: Ranking = hasBoth ? chosen : byPlays.length > 0 ? 'plays' : 'time'
  const tunes: RankedTune[] =
    ranking === 'plays'
      ? byPlays.map(({ tune_id, plays }) => ({ tune_id, amount: plays, value: countPlays(plays) }))
      : byTime.map(({ tune_id, ms }) => ({ tune_id, amount: ms, value: formatTimePlaying(ms) }))
  const top = tunes[0]?.amount ?? 0
  return (
    <StatsCard
      icon={Play}
      color="time_playing"
      title={MOST_PLAYED_HEADER}
      controls={
        hasBoth && (
          <SegmentedChoice
            label={MOST_PLAYED_RANKING_LABEL}
            segments={RANKINGS}
            selected={ranking}
            onChange={setChosen}
          />
        )
      }
      headline={tunesById.get(tunes[0]?.tune_id ?? '')?.title}
      secondary={ranking === 'plays' ? MOST_PLAYED_PLAYS_LINE : MOST_PLAYED_LINE}
    >
      <ul className="-mx-2 flex flex-col">
        {tunes.map(({ tune_id, amount, value }) => {
          const tune = tunesById.get(tune_id)
          const title = tune?.title ?? ''
          return (
            <RankedRow
              key={tune_id}
              mark={tuneKeyMark(tune)}
              name={title}
              value={value}
              fraction={amount / top}
              barColor={STATS_COLOR_VALUES.time_playing}
              action={{ to: statsTunePath(tune_id) }}
              label={rankedRowLabel(title, value)}
            />
          )
        })}
      </ul>
    </StatsCard>
  )
}
