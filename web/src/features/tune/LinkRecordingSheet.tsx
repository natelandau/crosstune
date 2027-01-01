import type { StorageUsage } from '../../db/meta'
import { PickerSheet } from '../../ui/PickerSheet'
import { RowListHeading } from '../../ui/RowList'
import type { ReportFailure } from '../../ui/useFailureReport'
import { NOTHING_MATCHES } from '../catalog/catalogCopy'
import { TuneQueueStartContext } from '../player/usePlaybackQueue'
import { SEARCH_RECORDINGS } from '../recordings/recordingsCopy'
import {
  LINK_RECORDING_TITLE,
  LINKED_TO_OTHER_TUNES,
  NO_RECORDINGS_TO_LINK,
  NOT_LINKED,
} from './linkRecordingCopy'
import type { LinkRecordingRow } from './linkRecordingGroups'
import { LinkRecordingRowView } from './LinkRecordingRow'
import { RECORDINGS_SECTION } from './tuneScreenCopy'
import { useLinkRecordingPicker } from './useLinkRecordingPicker'

/**
 * Links the musician's other recordings to a tune, several in one visit: those with no tune,
 * then those on another tune, which move here after a question. A press on a row added in this
 * visit undoes it. Picks apply at once, so Done alone closes it.
 */
export function LinkRecordingSheet({
  tune,
  isOpen,
  onClose,
  storage,
  localOnlyRows,
  report,
}: {
  tune: { id: string; title: string }
  isOpen: boolean
  onClose: () => void
  /** The server's storage report, read once by the page rather than by each row. */
  storage: StorageUsage | null
  /** `useLocalOnlyRows`, read once by the page. */
  localOnlyRows: ReadonlySet<string> | undefined
  /** The page's `useFailureReport`, for a link that fails once the sheet has closed. */
  report: ReportFailure
}) {
  const picker = useLinkRecordingPicker(isOpen, tune, report)
  const { groups, query } = picker
  const idle = !query.trim()
  const notLinked = groups?.notLinked ?? []
  const otherTunes = groups?.otherTunes ?? []
  const all = groups?.all ?? []

  const rowsOf = (rows: LinkRecordingRow[]) =>
    rows.map((row) => (
      <LinkRecordingRowView
        key={row.view.recording.id}
        row={row}
        tuneTitle={tune.title}
        storage={storage}
        localOnlyRows={localOnlyRows}
      />
    ))

  return (
    // A play from a row is a play of that recording alone, never a start of this tune's queue,
    // which the recordings not yet linked are not on.
    <TuneQueueStartContext value={null}>
      <PickerSheet
        title={LINK_RECORDING_TITLE}
        isOpen={isOpen}
        onOpenChange={(open) => {
          if (!open) onClose()
        }}
        selection={{ mode: 'multiple' }}
        search={{
          label: SEARCH_RECORDINGS,
          query,
          setQuery: picker.setQuery,
          onSubmit: picker.submit,
        }}
        list={{
          // A search's matches get their own list, so typing never carries the full list's scroll
          // position or row measurements into them.
          key: idle ? 'all' : 'matches',
          label: RECORDINGS_SECTION,
          onAction: (key) => {
            const row = all.find((each) => each.view.recording.id === key)
            if (row) picker.toggle(row)
          },
        }}
        hasRows={all.length > 0}
        loaded={groups !== null}
        emptyHint={NO_RECORDINGS_TO_LINK}
        noMatchesHint={NOTHING_MATCHES}
        error={picker.error}
        rows={
          <>
            {notLinked.length > 0 && (
              <>
                <RowListHeading id="not-linked">{NOT_LINKED}</RowListHeading>
                {rowsOf(notLinked)}
              </>
            )}
            {otherTunes.length > 0 && (
              <>
                <RowListHeading id="other-tunes">{LINKED_TO_OTHER_TUNES}</RowListHeading>
                {rowsOf(otherTunes)}
              </>
            )}
          </>
        }
      />
    </TuneQueueStartContext>
  )
}
