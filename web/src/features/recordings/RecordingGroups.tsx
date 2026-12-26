import { ChevronRight, ListChecks } from 'lucide-react'
import { memo, useId, useMemo, type MouseEvent, type ReactNode } from 'react'
import { Link } from 'react-router'
import type { StorageUsage } from '../../db/meta'
import { useStorage } from '../../db/useStorage'
import type { RowAction } from '../../ui/rowTypes'
import { rowActions } from '../../ui/sharedActions'
import { isPlainClick } from '../../ui/isPlainClick'
import { useLatest } from '../../ui/useLatest'
import { useSubheadingLevel } from '../../ui/headingLevel'
import { RECORDINGS_MAP_ROW_ORIGIN, RECORDINGS_ROW_ORIGIN } from '../player/playLog'
import { SELECT } from '../selection/selectionCopy'
import type { SelectionRowListProps } from '../selection/useScreenSelection'
import { MediaList, RecordingRow } from '../tune/MediaRow'
import type { Arrangement, RecordingSort } from './arrangeRecordings'
import { retryKind } from './recordingRow'
import { FILED_HEADER, UNFILED_HEADER } from './recordingsCopy'
import { useLocalOnlyRows } from './useRecordingRow'
import type { RecordingView } from './useRecordings'

/** The surface the rows are on, for reports of what they open and play. */
type RowSource = 'recordings' | 'recordings_map'

const PLAY_ORIGIN = {
  recordings: RECORDINGS_ROW_ORIGIN,
  recordings_map: RECORDINGS_MAP_ROW_ORIGIN,
} as const

interface RecordingGroupsProps extends Arrangement {
  source: RowSource
  sort: RecordingSort
  selecting?: boolean
  /** The screen's one selection, which every group's rows join while it is on. */
  selection?: SelectionRowListProps
  /** The address of a tune's page beside these groups. */
  tunePath: (tuneId: string) => string
  actionsFor: (view: RecordingView) => RowAction[]
  /** Opens selection with the recording selected. Left out, no row offers it. */
  onSelect?: (recordingId: string) => void
  onOpenTune: (tuneId: string) => void
  onRetry: (view: RecordingView, kind: 'upload' | 'transcode') => void
}

/** Recordings in their groups: the unfiled, then the filed, together or by tune. */
export function RecordingGroups({
  source,
  unfiled,
  filed,
  sort,
  selecting = false,
  selection,
  tunePath,
  actionsFor,
  onSelect,
  onOpenTune,
  onRetry,
}: RecordingGroupsProps) {
  const storage = useStorage() ?? null
  const localOnlyRows = useLocalOnlyRows()
  // One set of row handlers for the life of the groups, reading the latest render through a ref,
  // so the memoized rows re-render only when their own props change.
  const handlersRef = useLatest({ onSelect, onOpenTune, onRetry })
  const handlers = useMemo<RowHandlers>(
    () => ({
      onSelect: (view) => handlersRef.current.onSelect?.(view.recording.id),
      onOpenTune: (tuneId) => handlersRef.current.onOpenTune(tuneId),
      onRetry: (view, kind) => handlersRef.current.onRetry(view, kind),
    }),
    [handlersRef],
  )
  const row = (view: RecordingView, { grouped }: { grouped: boolean }) => (
    <GroupedRow
      key={view.recording.id}
      view={view}
      grouped={grouped}
      sort={sort}
      source={source}
      selecting={selecting}
      selectable={onSelect !== undefined}
      actionsFor={actionsFor}
      handlers={handlers}
      storage={storage}
      localOnlyRows={localOnlyRows}
    />
  )
  return (
    <>
      {unfiled.length > 0 && (
        <Group title={UNFILED_HEADER} selection={selection}>
          {unfiled.map((view) => row(view, { grouped: false }))}
        </Group>
      )}
      {filed.kind === 'flat'
        ? filed.views.length > 0 && (
            <Group title={FILED_HEADER} selection={selection}>
              {filed.views.map((view) => row(view, { grouped: false }))}
            </Group>
          )
        : filed.groups.map((group) => (
            <Group
              key={group.tuneId}
              title={group.tuneTitle}
              selection={selection}
              heading={
                <TuneHeading
                  tuneId={group.tuneId}
                  to={tunePath(group.tuneId)}
                  title={group.tuneTitle}
                  onOpen={onOpenTune}
                />
              }
            >
              {group.views.map((view) => row(view, { grouped: true }))}
            </Group>
          ))}
    </>
  )
}

interface RowHandlers {
  onSelect: (view: RecordingView) => void
  onOpenTune: (tuneId: string) => void
  onRetry: (view: RecordingView, kind: 'upload' | 'transcode') => void
}

/** A recording's row in a group. Memoized, so a new selection renders no row for it. */
const GroupedRow = memo(function GroupedRow({
  view,
  grouped,
  sort,
  source,
  selecting,
  selectable,
  actionsFor,
  handlers,
  storage,
  localOnlyRows,
}: {
  view: RecordingView
  /** Under a heading that names its tune. */
  grouped: boolean
  sort: RecordingSort
  source: RowSource
  selecting: boolean
  /** Whether the row's menu offers to start selection with it. */
  selectable: boolean
  actionsFor: (view: RecordingView) => RowAction[]
  handlers: RowHandlers
  storage: StorageUsage | null
  localOnlyRows: ReadonlySet<string> | undefined
}) {
  // Delete alone, on hover and swipe; the row's menu can also start selection with it.
  const actions = rowActions(actionsFor(view))
  const { tuneId } = view
  return (
    <RecordingRow
      row={{
        view,
        pinned: false,
        actions: {
          hover: actions,
          swipe: actions,
          menu: selectable
            ? [
                {
                  id: 'select',
                  label: SELECT,
                  icon: ListChecks,
                  onAction: () => handlers.onSelect(view),
                },
                ...actions,
              ]
            : actions,
        },
        error: retryKind(view) === 'upload' ? view.file?.error : null,
      }}
      tuneNamedAbove={grouped}
      sort={sort}
      selecting={selecting}
      onOpenTune={!grouped && tuneId ? () => handlers.onOpenTune(tuneId) : undefined}
      onRetry={(kind) => handlers.onRetry(view, kind)}
      playOrigin={PLAY_ORIGIN[source]}
      pageSource={source}
      storage={storage}
      localOnlyRows={localOnlyRows}
    />
  )
})

/** One group of recordings: a plain heading in the section heading role, then its rows. */
function Group({
  title,
  heading,
  selection,
  children,
}: {
  title: string
  /** Replaces the plain title, such as a tune's name that opens the tune. */
  heading?: ReactNode
  /** The screen's one selection, which every group's rows join while it is on. */
  selection?: SelectionRowListProps
  children: ReactNode
}) {
  const id = useId()
  const Heading = `h${useSubheadingLevel()}` as const
  return (
    <section aria-labelledby={id} className="pt-6 first:pt-2">
      <div className="flex min-h-11 items-center">
        <Heading id={id} className="t-heading min-w-0">
          {heading ?? title}
        </Heading>
      </div>
      <MediaList label={title} selection={selection}>
        {children}
      </MediaList>
    </section>
  )
}

/** A tune group's name, which opens the tune. */
function TuneHeading({
  tuneId,
  to,
  title,
  onOpen,
}: {
  tuneId: string
  to: string
  title: string
  onOpen: (tuneId: string) => void
}) {
  // The link keeps its address for a new tab or window; a plain click opens it in place.
  const open = (event: MouseEvent) => {
    if (!isPlainClick(event)) return
    event.preventDefault()
    onOpen(tuneId)
  }
  return (
    <Link to={to} onClick={open} className="inline-flex max-w-full items-center gap-1">
      <span className="truncate">{title}</span>
      <ChevronRight className="text-secondary size-5 shrink-0" aria-hidden />
    </Link>
  )
}
