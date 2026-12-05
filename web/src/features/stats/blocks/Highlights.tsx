import { AudioLines, CalendarDays, History, Mic, Music, Star, type LucideIcon } from 'lucide-react'
import { useId } from 'react'
// eslint-disable-next-line no-restricted-imports -- Chart blocks
import { Button as AriaButton } from 'react-aria-components'
import { Link } from 'react-router'
import { useOpenRecordingPage, type OpenRecordingPage } from '../../player/recordingPageOpener'
import type { StatsColor } from '../../../theme/tokens'
import { statsTunePath } from '../../settings/settingsPaths'
import { localDate } from '../calendar'
import {
  addedMonthLine,
  countRecordings,
  dayLabel,
  formatRecordingLength,
  HIGHLIGHT_LABELS,
  HIGHLIGHTS_HEADER,
  onThisDayLine,
  playingRecordingsPart,
  rarityLine,
  recordedTotal,
  recordingsMadePart,
  SUMMARY_SEPARATOR,
  tunesAddedPart,
} from '../copy'
import { equivalenceText } from '../equivalences'
import { STATS_COLOR_VALUES } from '../measures'
import type { Highlight, OnThisDay, StatsInput } from '../types'
import { PRESS } from '../../../ui/press'
import { TintFill } from './TintFill'

const RECORDING_KINDS: readonly OnThisDay['kind'][] = ['first_recording', 'recording']

/** The names a card's value and detail need. */
export interface HighlightSources {
  input: StatsInput
  today: string
  tuneTitles: ReadonlyMap<string, string>
  /** What a recording is called: its tune's title, else its label, else null. */
  recordingTitles: ReadonlyMap<string, string | null>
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
  onSelectBusiestDay: ((date: string) => void) | undefined,
  openRecording: OpenRecordingPage | null,
): Card {
  const { input, tuneTitles, recordingTitles } = sources
  switch (highlight.kind) {
    case 'busiest_day': {
      // A day with no time playing reads as what else happened on it.
      const parts = [
        highlight.recordings > 0 ? recordingsMadePart(highlight.recordings) : null,
        highlight.tunes_added > 0 ? tunesAddedPart(highlight.tunes_added) : null,
      ].filter((part) => part !== null)
      return {
        icon: CalendarDays,
        color: 'time_playing',
        label: HIGHLIGHT_LABELS.busiest_day,
        value: dayLabel(highlight.date, sources.today),
        detail:
          highlight.playing_ms > 0
            ? playingRecordingsPart(highlight.playing_ms)
            : parts.join(SUMMARY_SEPARATOR) || null,
        action: onSelectBusiestDay && { onPress: () => onSelectBusiestDay(highlight.date) },
      }
    }
    case 'longest_recording':
      return {
        icon: Mic,
        color: 'recordings',
        label: HIGHLIGHT_LABELS.longest_recording,
        value: formatRecordingLength(highlight.length_ms),
        detail: recordingTitles.get(highlight.recording_id) ?? null,
        action: recordingOpen(input, highlight.recording_id, openRecording),
      }
    case 'most_recorded':
      return {
        icon: Music,
        color: 'tunes_added',
        label: HIGHLIGHT_LABELS.most_recorded,
        value: tuneTitles.get(highlight.tune_id) ?? null,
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
              equivalence.tune_id ? tuneTitles.get(equivalence.tune_id) : undefined,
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
        label: rarityLine(rarity),
        value: tuneTitles.get(rarity.tune_id) ?? null,
        detail: added ? addedMonthLine(added) : null,
        action: { to: statsTunePath(rarity.tune_id) },
      }
    }
    case 'on_this_day': {
      const { line } = highlight
      const isRecording = RECORDING_KINDS.includes(line.kind)
      const title = isRecording
        ? (recordingTitles.get(line.id) ?? null)
        : (tuneTitles.get(line.id) ?? null)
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
  const color = STATS_COLOR_VALUES[card.color]
  const Glyph = card.icon
  const labelledBy = [`${id}-label`, card.value && `${id}-value`, card.detail && `${id}-detail`]
    .filter(Boolean)
    .join(' ')
  // The press squeezes without a hover tint: a tint over the card's own would take its glyph
  // under 3:1.
  const className = `relative flex h-full min-h-36 w-full flex-col justify-between gap-3 rounded-(--radius) p-3.5 text-left ${card.action ? PRESS : ''}`
  const body = (
    <>
      <TintFill color={color} />
      {/* Text on the tint is primary: secondary text falls under 4.5:1 there. */}
      <span className="relative flex items-center gap-2">
        <span
          aria-hidden
          className="relative flex size-6 shrink-0 items-center justify-center rounded-(--radius-item)"
          style={{ color }}
        >
          <Glyph className="relative size-3.5" aria-hidden />
        </span>
        <span id={`${id}-label`} className="t-caption text-primary">
          {card.label}
        </span>
      </span>
      <span className="relative flex flex-col gap-0.5">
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
  if (card.action === undefined) return <div className={className}>{body}</div>
  if ('to' in card.action) {
    return (
      <Link to={card.action.to} aria-labelledby={labelledBy} className={className}>
        {body}
      </Link>
    )
  }
  return (
    <AriaButton onPress={card.action.onPress} aria-labelledby={labelledBy} className={className}>
      {body}
    </AriaButton>
  )
}

/**
 * The Highlights row: a tinted card per highlight the period holds, each with a label, a large
 * value, and one line of detail. The row scrolls sideways on a narrow page and fills one row on
 * a wide one. Busiest day selects its day in Activity, when Activity can show it; the other cards open what they name.
 */
export function Highlights({
  highlights,
  sources,
  busiestDaySelectable,
  onSelectBusiestDay,
}: {
  highlights: readonly Highlight[]
  sources: HighlightSources
  /** Whether Activity can show the busiest day; without it the card opens nothing. */
  busiestDaySelectable: boolean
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
      <ul className="-mx-4 -my-1 flex snap-x gap-2.5 overflow-x-auto px-4 py-1 @xl:mx-0 @xl:grid @xl:auto-cols-fr @xl:grid-flow-col @xl:overflow-visible @xl:px-0">
        {highlights.map((highlight, index) => (
          <li key={`${highlight.kind}:${index}`} className="w-56 shrink-0 snap-start @xl:w-auto">
            <HighlightCard
              card={cardOf(
                highlight,
                sources,
                busiestDaySelectable ? onSelectBusiestDay : undefined,
                openRecording,
              )}
            />
          </li>
        ))}
      </ul>
    </section>
  )
}
