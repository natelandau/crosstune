import { Link } from 'lucide-react'
import type { StorageUsage } from '../../db/meta'
import { PickGlyph } from '../../ui/PickGlyph'
import { Row } from '../../ui/Row'
import { RECORDINGS_ROW_ORIGIN } from '../player/playLog'
import { DEFAULT_SORT } from '../recordings/arrangeRecordings'
import { LOCKED } from '../recordings/recordingNames'
import { RecordingSlot } from '../recordings/RecordingSlot'
import { useRecordingRow } from '../recordings/useRecordingRow'
import {
  linkedToLine,
  linkRecordingName,
  movedFromLine,
  unlinkRecordingName,
} from './linkRecordingCopy'
import type { LinkRecordingRow } from './linkRecordingGroups'
import { PlainLine, MediaDetailsLine } from './MediaRow'

/**
 * One recording in the tune's Link Recording picker: the Recordings tab row's lines and states,
 * its play control moved to the start, and the pick glyph at the end. A press on the row picks
 * it, so no line opens anything and the row never offers Retry.
 */
export function LinkRecordingRowView({
  row,
  tuneTitle,
  storage,
  localOnlyRows,
}: {
  row: LinkRecordingRow
  /** The title of the tune the picker links to, which names a press that undoes a pick. */
  tuneTitle: string
  /** The server's storage report, read once by the list rather than by each row. */
  storage: StorageUsage | null
  /** `useLocalOnlyRows`, read once by the list. */
  localOnlyRows: ReadonlySet<string> | undefined
}) {
  const { view, origin: was, added } = row
  const data = useRecordingRow(view, {
    tuneNamedAbove: true,
    // The groups list newest added first, so the meta line shows the date added, as the
    // Recordings tab does in its default sort.
    sort: DEFAULT_SORT.sort,
    origin: RECORDINGS_ROW_ORIGIN,
    storage,
    localOnlyRows,
  })
  const { title, control, slot, origin } = data
  const meta = data.meta.join(' · ')
  const tuneLine =
    was.kind === 'otherTune'
      ? added
        ? movedFromLine(was.tuneTitle)
        : linkedToLine(was.tuneTitle)
      : null
  const rowText = [title, meta, origin?.site, tuneLine].filter(Boolean).join(', ')
  return (
    <Row
      id={view.recording.id}
      textValue={added ? unlinkRecordingName(rowText, tuneTitle) : linkRecordingName(rowText)}
      description={data.locked ? LOCKED : undefined}
      stacked
      leading={
        <RecordingSlot
          control={control}
          offline={data.offlineDownload}
          title={title}
          onPress={slot}
          keepFromRow
        />
      }
      title={title}
      detail={
        <>
          {data.meta.length > 0 && <MediaDetailsLine parts={data.meta} />}
          {origin && <PlainLine>{origin.site}</PlainLine>}
          {tuneLine && (
            <PlainLine glyph={<Link className="size-4 shrink-0" aria-hidden />}>
              {tuneLine}
            </PlainLine>
          )}
          {data.error && <span className="text-danger block">{data.error}</span>}
        </>
      }
      trailing={<PickGlyph added={added} />}
      dimmed={data.offlineDownload || data.disabled}
      playing={data.loaded}
    />
  )
}
