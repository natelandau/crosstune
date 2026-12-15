import { foldText } from '../../text/fold'
import { newestAddedFirst } from '../recordings/arrangeRecordings'
import { recordingSearchFields } from '../recordings/recordingMatch'
import type { RecordingView } from '../recordings/useRecordings'

/** Where a recording was before this visit linked it: no tune, or another tune. */
export type LinkRecordingOrigin = { kind: 'unfiled' } | { kind: 'otherTune'; tuneTitle: string }

export interface LinkRecordingRow {
  view: RecordingView
  origin: LinkRecordingOrigin
  /** Linked or moved to this tune during the open visit. */
  added: boolean
}

/** A listed row with its search text folded once, so a new query only compares. */
export interface SearchableLinkRecordingRow {
  row: LinkRecordingRow
  folded: string[]
}

export interface LinkRecordingGroups {
  notLinked: LinkRecordingRow[]
  otherTunes: LinkRecordingRow[]
  /** Both groups in the order they show. */
  all: LinkRecordingRow[]
}

function originOf(view: RecordingView): LinkRecordingOrigin {
  return view.tuneId ? { kind: 'otherTune', tuneTitle: view.tuneTitle ?? '' } : { kind: 'unfiled' }
}

/**
 * Build every recording a tune's Link Recording picker can list, newest added first, so the
 * picker shows the same rows and order on every render. `added` holds each recording linked
 * during the open visit with where it came from: it keeps that row in place, though it is on
 * this tune now, until the visit ends. Any other recording on this tune is left out.
 */
export function linkRecordingRows(
  views: readonly RecordingView[],
  tuneId: string,
  added: ReadonlyMap<string, LinkRecordingOrigin>,
): SearchableLinkRecordingRow[] {
  const rows: LinkRecordingRow[] = []
  for (const view of views) {
    const origin = added.get(view.recording.id)
    if (origin) rows.push({ view, origin, added: true })
    else if (view.tuneId !== tuneId) rows.push({ view, origin: originOf(view), added: false })
  }
  rows.sort((a, b) => newestAddedFirst(a.view, b.view))
  return rows.map((row) => {
    // Searched by the tune it came from, so a row moved this visit never matches this tune's
    // title.
    const tuneTitle = row.origin.kind === 'otherTune' ? row.origin.tuneTitle : null
    return { row, folded: recordingSearchFields({ ...row.view, tuneTitle }).map(foldText) }
  })
}

/** Narrow the rows from `linkRecordingRows` by a query and split them into their groups. */
export function groupLinkRecordingRows(
  rows: readonly SearchableLinkRecordingRow[],
  query: string,
): LinkRecordingGroups {
  const needle = foldText(query)
  const notLinked: LinkRecordingRow[] = []
  const otherTunes: LinkRecordingRow[] = []
  for (const { row, folded } of rows) {
    if (needle && !folded.some((field) => field.includes(needle))) continue
    if (row.origin.kind === 'unfiled') notLinked.push(row)
    else otherTunes.push(row)
  }
  return { notLinked, otherTunes, all: [...notLinked, ...otherTunes] }
}
