import {
  AudioLines,
  CalendarDays,
  Gauge,
  History,
  Mic,
  Music,
  Repeat,
  Repeat2,
  Star,
  type LucideIcon,
} from 'lucide-react'
import { useId, type CSSProperties } from 'react'
import type { Instrument } from '../../../api/vocabulary'
import { useOpenRecordingPage, type OpenRecordingPage } from '../../player/recordingPageOpener'
import type { StatsColor } from '../../../theme/tokens'
import { statsTunePath } from '../../settings/settingsPaths'
import { formatDuration } from '../../../text/format'
import { localDate } from '../calendar'
import {
  activityDayParts,
  addedMonthLine,
  countRecordings,
  dayLabel,
  HIGHLIGHT_LABELS,
  HIGHLIGHTS_HEADER,
  loopName,
  mostLoopedDetail,
  onThisDayLine,
  playingRecordingsPart,
  playsInARow,
  rarityLine,
  recordedTotal,
  speedChange,
  SUMMARY_SEPARATOR,
} from '../copy'
import { equivalenceText } from '../equivalences'
import { emptyActivityDay } from '../periodStats'
import { STATS_CARD_TINT_VALUES } from '../measures'
import type { Highlight, OnThisDay, StatsInput, StatsTune } from '../types'
import { PressableRow } from '../../../ui/PressableRow'
import { IconSquare } from './IconSquare'

const RECORDING_KINDS: readonly OnThisDay['kind'][] = ['first_recording', 'recording']

/** The names a card's value and detail need. */
export interface HighlightSources {
  input: StatsInput
  today: string
  /** Every tune, deleted ones included, for the cards that name a tune. */
  tunesById: ReadonlyMap<string, StatsTune>
  /** What a recording is called: its tune's title, else its label, else null. */
  recordingTitles: ReadonlyMap<string, string | null>
  played: ReadonlySet<Instrument>
}

/** What pressing a card does: open a path, or run a handler. None for a card that opens nothing. */
type CardAction = { to: string } | { onPress: () => void } | undefined

interface Card {
  icon: LucideIcon
  color: StatsColor
  label: string
  value: string | null
  detail: string | null
  action: CardAction
}

/** Opens a recording's page from the stats, so its open reports the stats as its source. */
function recordingOpen(
  input: StatsInput,
  recordingId: string,
  openRecording: OpenRecordingPage | null,
): CardAction {
  if (!openRecording) return undefined
  const tuneId = input.recordings.find((recording) => recording.id === recordingId)?.tune_id
  return { onPress: () => openRecording(recordingId, { source: 'stats', tuneId: tuneId ?? null }) }
}

/** The local date the musician added a tune, or null for a tune not in the catalog. */
function addedDate(input: StatsInput, tuneId: string): string | null {
  const entry = input.user_tunes.find(
    (userTune) => userTune.tune_id === tuneId && !userTune.deleted_at,
  )
  return entry ? localDate(entry.created_at, input.time_zone) : null
}

function cardOf(
  highlight: Highlight,
  sources: HighlightSources,
  onSelectBusiestDay: (date: string) => void,
  openRecording: OpenRecordingPage | null,
): Card {
  const { input, tunesById, recordingTitles } = sources
  const titleOf = (tuneId: string) => tunesById.get(tuneId)?.title ?? null
  switch (highlight.kind) {
    case 'busiest_day': {
      // A day with no time playing reads as what else happened on it.
      const parts = activityDayParts({
        ...emptyActivityDay(highlight.date),
        recordings: highlight.recordings,
        tunes_added: highlight.tunes_added,
      })
      return {
        icon: CalendarDays,
        color: 'time_playing',
        label: HIGHLIGHT_LABELS.busiest_day,
        value: dayLabel(highlight.date, sources.today),
        detail:
          highlight.playing_ms > 0
            ? playingRecordingsPart(highlight.playing_ms)
            : parts.join(SUMMARY_SEPARATOR) || null,
        action: highlight.selectable
          ? { onPress: () => onSelectBusiestDay(highlight.date) }
          : undefined,
      }
    }
    case 'on_repeat':
      return {
        icon: Repeat,
        color: 'time_playing',
        label: HIGHLIGHT_LABELS.on_repeat,
        value: titleOf(highlight.tune_id),
        detail: playsInARow(highlight.plays),
        action: { to: statsTunePath(highlight.tune_id) },
      }
    case 'speed_gain':
      return {
        icon: Gauge,
        color: 'time_playing',
        label: HIGHLIGHT_LABELS.speed_gain,
        value: titleOf(highlight.tune_id),
        detail: speedChange(highlight.from_percent, highlight.to_percent),
        action: { to: statsTunePath(highlight.tune_id) },
      }
    case 'most_looped':
      return {
        icon: Repeat2,
        color: 'time_playing',
        label: HIGHLIGHT_LABELS.most_looped,
        value: loopName(highlight.label, highlight.start_ms, highlight.end_ms),
        detail: mostLoopedDetail(
          highlight.tune_id === null ? null : titleOf(highlight.tune_id),
          highlight.ms,
        ),
        action: highlight.tune_id === null ? undefined : { to: statsTunePath(highlight.tune_id) },
      }
    case 'longest_recording':
      return {
        icon: Mic,
        color: 'recordings',
        label: HIGHLIGHT_LABELS.longest_recording,
        value: formatDuration(highlight.length_ms),
        detail: recordingTitles.get(highlight.recording_id) ?? null,
        action: recordingOpen(input, highlight.recording_id, openRecording),
      }
    case 'most_recorded':
      return {
        icon: Music,
        color: 'tunes_added',
        label: HIGHLIGHT_LABELS.most_recorded,
        value: titleOf(highlight.tune_id),
        detail: countRecordings(highlight.count),
        action: { to: statsTunePath(highlight.tune_id) },
      }
    case 'recorded': {
      const { equivalence } = highlight
      return {
        icon: AudioLines,
        color: 'recordings',
        label: HIGHLIGHT_LABELS.recorded,
        value: recordedTotal(highlight.total_ms),
        detail: equivalence
          ? equivalenceText(
              equivalence,
              equivalence.tune_id ? tunesById.get(equivalence.tune_id)?.title : undefined,
            )
          : null,
        action: undefined,
      }
    }
    case 'rarity': {
      const { rarity } = highlight
      const added = addedDate(input, rarity.tune_id)
      return {
        icon: Star,
        color: 'tunes_learned',
        label: rarityLine(rarity, sources.played),
        value: titleOf(rarity.tune_id),
        detail: added ? addedMonthLine(added) : null,
        action: { to: statsTunePath(rarity.tune_id) },
      }
    }
    case 'on_this_day': {
      const { line } = highlight
      const isRecording = RECORDING_KINDS.includes(line.kind)
      const title = isRecording ? (recordingTitles.get(line.id) ?? null) : titleOf(line.id)
      return {
        icon: History,
        color: 'people',
        label: HIGHLIGHT_LABELS.on_this_day,
        value: title,
        detail: onThisDayLine(line, title),
        action: isRecording
          ? recordingOpen(input, line.id, openRecording)
          : { to: statsTunePath(line.id) },
      }
    }
  }
}

function HighlightCard({ card }: { card: Card }) {
  const id = useId()
  const tint = { background: STATS_CARD_TINT_VALUES[card.color] }
  const labelledBy = [`${id}-label`, card.value && `${id}-value`, card.detail && `${id}-detail`]
    .filter(Boolean)
    .join(' ')
  const className = 'flex h-full min-h-36 w-full flex-col justify-between gap-3 p-3.5 text-left'
  const body = (
    <>
      {/* Text on the tint is primary: secondary text falls under 4.5:1 there. */}
      <span className="flex items-center gap-2">
        <IconSquare icon={card.icon} color={card.color} size="small" tinted={false} />
        <span id={`${id}-label`} className="t-caption text-primary">
          {card.label}
        </span>
      </span>
      <span className="flex flex-col gap-0.5">
        {card.value && (
          <span id={`${id}-value`} className="t-screen-title t-num">
            {card.value}
          </span>
        )}
        {card.detail && (
          <span id={`${id}-detail`} className="t-secondary text-primary">
            {card.detail}
          </span>
        )}
      </span>
    </>
  )
  if (card.action === undefined) {
    return (
      <div className={`${className} rounded-(--radius)`} style={tint}>
        {body}
      </div>
    )
  }
  return 'to' in card.action ? (
    <PressableRow
      variant="card"
      to={card.action.to}
      aria-labelledby={labelledBy}
      className={className}
      style={tint}
    >
      {body}
    </PressableRow>
  ) : (
    <PressableRow
      variant="card"
      onPress={card.action.onPress}
      aria-labelledby={labelledBy}
      className={className}
      style={tint}
    >
      {body}
    </PressableRow>
  )
}

/**
 * The Highlights row: a tinted card per highlight the period holds, each with a label, a large
 * value, and one line of detail. The row scrolls sideways on a narrow page. On a wide one the
 * cards fill one row when each has room for its value, else they go in rows of three. Busiest
 * day selects its day in Activity, when Activity can show it; the other cards open what they
 * name.
 */
export function Highlights({
  highlights,
  sources,
  onSelectBusiestDay,
}: {
  highlights: readonly Highlight[]
  sources: HighlightSources
  /** Selects a Busiest day whose year shows Activity; any other Busiest day opens nothing. */
  onSelectBusiestDay: (date: string) => void
}) {
  const titleId = useId()
  const openRecording = useOpenRecordingPage()
  return (
    <section aria-labelledby={titleId} className="flex min-w-0 flex-col gap-2.5">
      <h2 id={titleId} className="t-heading">
        {HIGHLIGHTS_HEADER}
      </h2>
      {/* The vertical padding keeps a card's focus ring clear of the scroll box's clip. */}
      <ul
        className="highlights-row @stats-columns:mx-0 @stats-columns:grid @stats-columns:grid-cols-(--highlights-columns) @stats-columns:overflow-visible @stats-columns:px-0 -mx-4 -my-1 flex snap-x overflow-x-auto px-4 py-1"
        style={{ '--highlight-count': highlights.length } as CSSProperties}
      >
        {highlights.map((highlight, index) => (
          <li
            key={`${highlight.kind}:${index}`}
            className="@stats-columns:w-auto w-56 shrink-0 snap-start"
          >
            <HighlightCard card={cardOf(highlight, sources, onSelectBusiestDay, openRecording)} />
          </li>
        ))}
      </ul>
    </section>
  )
}
