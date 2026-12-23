import type { Instrument } from '../../api/vocabulary'
import type { LocalRecording } from '../../db/types'
import {
  isTuningKey,
  tuningKeyInstrument,
  tuningLabel,
  type TuningKey,
} from '../../domain/instruments'
import { isWebUrl } from '../../platform/openExternal'
import { knownRecordedDate } from '../../text/format'
import type { RowLink } from '../../ui/attributes/AttributeRowEditor'
import type { AttributeCardRow } from '../../ui/attributes/AttributesCard'
import { preloadDateControls } from '../../ui/form/LazyDateControls'
import { KEY } from '../../ui/keyName'
import { PLAYERS_LABEL } from '../recordings/recordingsCopy'
import type { RecordingView } from '../recordings/useRecordings'
import { keyRowText } from '../tune/keyMode'
import { addableTunings, tuningDetailRows, type TuningRowId } from '../tune/tuningRows'
import { RECORDED_HEADER } from '../stats/copy'
import { LINKED_TUNE_LABEL, openSourceLabel, SOURCE_LABEL } from './recordingPageCopy'

export type RecordingAttributeId = 'tune' | 'recorded' | 'players' | 'key' | 'source' | TuningRowId

/** The details a recording shows only once set. */
export type AddableRecordingDetail = 'key' | 'source' | TuningKey

export interface RecordingAttributeRow extends AttributeCardRow {
  id: RecordingAttributeId
}

/** What a detail is called: on its row, its editor, and Add Detail…'s menu. */
export function addableDetailLabel(
  id: AddableRecordingDetail,
  played: ReadonlySet<Instrument>,
): string {
  if (isTuningKey(id)) return tuningLabel(tuningKeyInstrument(id), played)
  return id === 'key' ? KEY : SOURCE_LABEL
}

const hasSource = (recording: LocalRecording) =>
  Boolean(recording.source_name || recording.source_url)

const keyText = (recording: LocalRecording) => keyRowText(recording.key, recording.mode)

/**
 * The details a recording leaves empty, in the order its Details box shows them, for Add
 * Detail…'s menu.
 * @param instruments The instruments the musician plays, whose empty tunings are offered with
 *   those of any other instrument the recording holds a capo for.
 */
export function addableRecordingDetails(
  recording: LocalRecording,
  instruments: ReadonlySet<Instrument>,
): AddableRecordingDetail[] {
  return [
    ...(keyText(recording) === null ? (['key'] as const) : []),
    ...addableTunings(recording.tunings, instruments),
    ...(hasSource(recording) ? [] : (['source'] as const)),
  ]
}

const HAS_SCHEME = /^[a-z][a-z0-9+.-]*:\/\//i

/**
 * The page a Source link opens: the address as typed when it starts with a scheme and `//`,
 * else with `https://` before it, since people often leave the scheme off. Undefined when the
 * result is no web page, so the row shows no button.
 */
function sourceLink(recording: LocalRecording): RowLink | undefined {
  const typed = recording.source_url?.trim()
  if (!typed) return undefined
  const url = HAS_SCHEME.test(typed) ? typed : `https://${typed}`
  if (!isWebUrl(url)) return undefined
  return { url, label: openSourceLabel(recording.source_name || typed) }
}

/**
 * A recording's detail rows, in the order every layout shows them: the tune it is filed under,
 * which runs `openTune` on press, only while it has one, then Recorded and Players, set or not,
 * then Key, with its mode, each tuning and capo, and Source only once set. Tunings wait until the
 * instruments `played` are read, since those decide what a banjo is called.
 */
export function recordingRows(
  view: RecordingView,
  { openTune, played }: { openTune: () => void; played: ReadonlySet<Instrument> | undefined },
): RecordingAttributeRow[] {
  const { recording } = view
  const rows: RecordingAttributeRow[] = [
    ...(view.tuneId
      ? [
          {
            id: 'tune' as const,
            label: LINKED_TUNE_LABEL,
            text: view.tuneTitle,
            onPress: openTune,
            chevron: true,
          },
        ]
      : []),
    {
      id: 'recorded',
      label: RECORDED_HEADER,
      text: knownRecordedDate(recording),
      onPressStart: preloadDateControls,
    },
    { id: 'players', label: PLAYERS_LABEL, text: null, names: recording.player_names },
  ]
  const key = keyText(recording)
  if (key) rows.push({ id: 'key', label: KEY, ...key })
  if (played)
    rows.push(...tuningDetailRows(recording.tunings, played).filter((row) => row.text !== null))
  if (hasSource(recording)) {
    rows.push({
      id: 'source',
      label: SOURCE_LABEL,
      text: recording.source_name || recording.source_url || null,
      link: sourceLink(recording),
    })
  }
  return rows
}
