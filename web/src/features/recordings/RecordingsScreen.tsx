import {
  AudioLines,
  ChevronRight,
  Ellipsis,
  FileDown,
  ListChecks,
  SlidersHorizontal,
  X,
} from 'lucide-react'
import {
  memo,
  useId,
  useMemo,
  useRef,
  useState,
  type MouseEvent,
  type ReactElement,
  type ReactNode,
} from 'react'
import { Link, useNavigate, useParams } from 'react-router'
import { useStorage } from '../../db/useStorage'
import { NOTHING_MATCHES } from '../catalog/catalogCopy'
import type { SortChoice } from './arrangeRecordings'
import { retryKind } from './recordingRow'
import {
  countRecordings,
  FILED_HEADER,
  IMPORT_AUDIO,
  NO_RECORDINGS_HINT,
  NO_RECORDINGS_TITLE,
  SEARCH_RECORDINGS,
  SELECT_RECORDINGS,
  UNFILED_HEADER,
} from './recordingsCopy'
import { RECORDING_SORT_OPTIONS } from './sortCopy'
import type { RecordingView } from './useRecordings'
import { useLocalOnlyRows } from './useRecordingRow'
import { useRecordingsScreen } from './useRecordingsScreen'
import { useRecordingBulkActions } from './useRecordingBulkActions'
import { LinkToTuneSheet } from './LinkToTuneSheet'
import { RecordingExportSheet } from './export/RecordingExportSheet'
import { SelectionBar } from '../selection/SelectionBar'
import {
  useScreenSelection,
  useSelectionList,
  type SelectionRowListProps,
} from '../selection/useScreenSelection'
import { RECORDINGS_ROW_ORIGIN } from '../player/playLog'
import { FILTERS, filtersLabel, removeFilterLabel } from '../../ui/filterCopy'
import { SORT, sortControlName, sortMenuChoices } from '../../ui/sortCopy'
import { useLatest } from '../../ui/useLatest'
import type { RowAction } from '../../ui/rowTypes'
import type { StorageUsage } from '../../db/meta'
import type { RecordingSort } from './arrangeRecordings'
import { useFileDrop } from '../../ui/useFileDrop'
import { useFocusFallback } from '../../ui/useFocusFallback'
import { destination } from '../../layout/destinations'
import { sortCommand, useScreenCommand } from '../../app/screenCommands'
import { useStampedDensity } from '../../platform/density'
import { useFrame } from '../../platform/frame'
import { RootBar } from '../../layout/RootBar'
import { MediaList, RecordingRow } from '../tune/MediaRow'
import { rowActions } from '../../ui/sharedActions'
import { SELECT } from '../selection/selectionCopy'
import { tunePick } from '../tune/tunePick'
import { IconButton } from '../../ui/IconButton'
import { FiltersBarButton } from '../../ui/FiltersBarButton'
import { Capsule } from '../../ui/Capsule'
import { useConfirm } from '../../ui/Confirm'
import { Button } from '../../ui/Button'
import { EmptyState, EmptyStateSlot } from '../../ui/EmptyState'
import { ErrorLine } from '../../ui/ErrorLine'
import { FilterRow } from '../../ui/FilterRow'
import { ListHeader } from '../../ui/ListHeader'
import { Menu, type MenuEntry } from '../../ui/Menu'
import { MORE_ACTIONS } from '../../ui/menuCopy'
import { useToast } from '../../ui/Toast'
import { SearchField } from '../../ui/SearchField'
import { useSearchTarget } from '../keyboard/searchTarget'
import { DropOverlay } from './DropOverlay'
import { RecordingsFilterSheet } from './RecordingsFilterSheet'
import {
  ANY_PICK,
  RECORDINGS_FILTER_FIELDS,
  recordingsFilterTokenLabel,
  recordingsFilterTokenName,
} from './recordingsFilters'
import { StorageSummary } from './StorageSummary'
import { useHadContent } from '../../ui/useHadContent'
import { useRecordingLimitGate } from '../plan/useRecordingLimitGate'
import { useRecordPulseOnFirstVisit } from '../../app/recordPulse'

const RECORDINGS = destination('recordings')

/** The name of the row that holds the recordings' set filters. */
export const RECORDINGS_FILTER_ROW = 'Filter recordings'

const tunePath = (tuneId: string) => `${RECORDINGS.root}/${tuneId}`

/**
 * Every recording, unfiled first and then filed, with Import as the bar's button, search and the
 * filters to narrow, and the account's storage at the foot. Files dropped on the column
 * on pointer import as unfiled recordings.
 */
export function RecordingsScreen() {
  const navigate = useNavigate()
  const { tuneId: openTuneId } = useParams()
  const pointer = useStampedDensity() === 'pointer'
  // Between tunes the page replaces the one before, so opening one tune after another does
  // not leave an entry in history for each.
  const openTune = (tuneId: string) => {
    if (tuneId === openTuneId) return
    void navigate(tunePath(tuneId), {
      replace: openTuneId !== undefined,
      state: tunePick(),
    })
  }
  const confirm = useConfirm()
  const toast = useToast()
  const screen = useRecordingsScreen({ confirm })
  const { ready, unfiled, filed, listedViews, sort, actionsFor, retry, error } = screen
  const hadRecordings = useHadContent(ready && screen.listed > 0)
  const hadNoRecordings = useHadContent(ready && screen.listed === 0)
  const [filtersOpen, setFiltersOpen] = useState(false)
  const titleRef = useRef<HTMLHeadingElement>(null)
  const searchRef = useRef<HTMLInputElement>(null)
  useSearchTarget(searchRef)
  // Each set filter's removable capsule, in sheet order.
  const tokens = RECORDINGS_FILTER_FIELDS.flatMap((field) => {
    const pick = screen.filters[field]
    return pick.kind === 'any'
      ? []
      : [
          {
            field,
            label: recordingsFilterTokenLabel(field, pick, screen.instruments),
            spoken: recordingsFilterTokenName(field, pick, screen.instruments),
          },
        ]
  })
  const filterSet = tokens.length > 0
  const filtersClosed = useFocusFallback(titleRef, {
    controls: {
      filters: screen.showsFilters,
      ...Object.fromEntries(tokens.map((token) => [`token:${token.field}`, true])),
    },
    trigger: screen.showsFilters,
    sheetOpen: filtersOpen,
  })
  // One selection over both sections, so a selection can span the unfiled and the filed.
  const visibleIds = useMemo(() => listedViews.map((view) => view.recording.id), [listedViews])
  const selection = useScreenSelection(visibleIds)
  const selecting = selection.active
  const { isSelected } = selection.selection
  const selectedViews = useMemo(
    () => listedViews.filter((view) => isSelected(view.recording.id)),
    [listedViews, isSelected],
  )
  const bulk = useRecordingBulkActions({
    active: selecting,
    views: selectedViews,
    onExit: selection.exit,
    confirm,
    toast: toast.show,
  })
  // Every section shares the selection. The rows are recordings, so a tune open beside them joins
  // none.
  const { moreRef, rowsRef, fromMore, fromRow, restore, rowListProps } = useSelectionList(
    selection,
    { buttons: bulk.buttons, openId: null },
  )

  // Off wide a tune page covers the list, so its commands go with it.
  const frame = useFrame()
  const phone = frame === 'phone'
  const setCount = screen.setCount
  const listShown = frame === 'wide' || openTuneId === undefined
  useScreenCommand(
    { id: 'selectRecordings', label: SELECT_RECORDINGS, run: fromMore },
    listShown && !selecting && ready && screen.listed > 0,
  )
  useScreenCommand(
    sortCommand(RECORDING_SORT_OPTIONS, sort, screen.setSort),
    listShown && !selecting && ready && screen.listed > 0,
  )
  const filtersShown = phone && screen.showsFilters
  const more: MenuEntry[] = [
    { id: 'select', label: SELECT_RECORDINGS, icon: ListChecks, onAction: fromMore },
  ]
  const refuseAtLimit = useRecordingLimitGate()
  // With no room for another recording, Import and a drop answer with the Plan sheet. Judged
  // again once the files are picked, since the picker can stay open while another device adds one.
  const importFiles = (files: File[]) => {
    if (!refuseAtLimit('import_audio')) void screen.importFiles(files)
  }
  const drop = useFileDrop(pointer ? importFiles : undefined)
  const audioPicker = useAudioFilePicker({
    onFiles: importFiles,
    refuseAtLimit: () => refuseAtLimit('import_audio'),
  })
  useRecordPulseOnFirstVisit(ready && screen.total === 0)

  const storage = useStorage() ?? null
  const localOnlyRows = useLocalOnlyRows()
  // One set of row handlers for the life of the screen, reading the latest render through a ref,
  // so the memoized rows re-render only when their own props change.
  const rowHandlersRef = useLatest({ select: fromRow, openTune, retry })
  const rowHandlers = useMemo<RowHandlers>(
    () => ({
      onSelect: (view) => rowHandlersRef.current.select(view.recording.id),
      onOpenTune: (tuneId) => rowHandlersRef.current.openTune(tuneId),
      onRetry: (view, kind) => rowHandlersRef.current.retry(view, kind),
    }),
    [rowHandlersRef],
  )
  const row = (view: RecordingView, { grouped }: { grouped: boolean }) => (
    <ScreenRow
      key={view.recording.id}
      view={view}
      grouped={grouped}
      sort={sort.sort}
      selecting={selecting}
      actionsFor={actionsFor}
      handlers={rowHandlers}
      storage={storage}
      localOnlyRows={localOnlyRows}
    />
  )

  return (
    <div {...drop.handlers} className="flex min-h-full flex-col">
      <RootBar
        title={RECORDINGS.label}
        titleRef={titleRef}
        selection={
          selecting ? (
            <SelectionBar
              selection={selection}
              noun={countRecordings}
              buttons={bulk.buttons}
              error={bulk.error}
              restoreFocus={restore}
              inRootBar={phone}
            />
          ) : undefined
        }
        actions={
          <>
            <IconButton icon={FileDown} label={IMPORT_AUDIO} onPress={audioPicker.open} />
            {filtersShown && (
              <FiltersBarButton count={setCount} onPress={() => setFiltersOpen(true)} />
            )}
            <Menu
              label={MORE_ACTIONS}
              trigger={<IconButton ref={moreRef} icon={Ellipsis} label={MORE_ACTIONS} />}
              items={more}
            />
          </>
        }
        search={
          <SearchField
            ref={searchRef}
            label={SEARCH_RECORDINGS}
            value={screen.query}
            onChange={screen.setQuery}
          />
        }
      />
      {audioPicker.input}
      <DropOverlay shown={drop.over} />
      {screen.showsFilters && (!phone || filterSet) && (
        <FilterRow label={RECORDINGS_FILTER_ROW}>
          {!phone && (
            <Capsule
              label={filtersLabel(setCount)}
              set={filterSet}
              aria-haspopup="dialog"
              aria-expanded={filtersOpen}
              onPress={() => setFiltersOpen(true)}
            >
              <SlidersHorizontal className="size-3.5" aria-hidden />
              {FILTERS}
              {filterSet && <span className="t-num">{setCount}</span>}
            </Capsule>
          )}
          {tokens.map((token) => (
            <Capsule
              key={token.field}
              label={removeFilterLabel(token.spoken)}
              set
              onPress={() => screen.setFilters({ [token.field]: ANY_PICK })}
            >
              {token.label}
              <X className="size-3.5" aria-hidden />
            </Capsule>
          ))}
        </FilterRow>
      )}
      <ErrorLine error={error} place="bar" />
      {ready && (
        <>
          {screen.countLabel !== null && (
            <ListHeader
              count={screen.countLabel}
              sort={screen.listed === 0 ? undefined : sortControl(sort, screen.setSort)}
            />
          )}
          <EmptyStateSlot show={screen.total === 0}>
            <EmptyState
              key="no-recordings"
              arriving={hadRecordings}
              icon={AudioLines}
              title={NO_RECORDINGS_TITLE}
              hint={NO_RECORDINGS_HINT}
              action={<Button variant="text" label={IMPORT_AUDIO} onPress={audioPicker.open} />}
              placeholder="recording"
            />
          </EmptyStateSlot>
          {screen.total > 0 && screen.listed === 0 && (
            <EmptyState arriving={hadRecordings} icon={AudioLines} title={NOTHING_MATCHES} />
          )}
          {screen.listed > 0 && (
            <div ref={rowsRef} className={`px-4 ${hadNoRecordings ? 'arrive' : ''}`}>
              {unfiled.length > 0 && (
                <Group title={UNFILED_HEADER} selection={rowListProps}>
                  {unfiled.map((view) => row(view, { grouped: false }))}
                </Group>
              )}
              {filed.kind === 'flat'
                ? filed.views.length > 0 && (
                    <Group title={FILED_HEADER} selection={rowListProps}>
                      {filed.views.map((view) => row(view, { grouped: false }))}
                    </Group>
                  )
                : filed.groups.map((group) => (
                    <Group
                      key={group.tuneId}
                      title={group.tuneTitle}
                      selection={rowListProps}
                      heading={
                        <TuneHeading
                          tuneId={group.tuneId}
                          title={group.tuneTitle}
                          onOpen={openTune}
                        />
                      }
                    >
                      {group.views.map((view) => row(view, { grouped: true }))}
                    </Group>
                  ))}
            </div>
          )}
          {screen.total > 0 && <StorageSummary />}
          <RecordingsFilterSheet
            isOpen={filtersOpen}
            onOpenChange={setFiltersOpen}
            fields={screen.filterFields}
            played={screen.instruments}
            filters={screen.filters}
            choices={screen.filterChoices}
            onChange={screen.setFilters}
            onClosed={filtersClosed}
          />
        </>
      )}
      <LinkToTuneSheet
        isOpen={bulk.linkOpen}
        onClose={bulk.closeLink}
        onPick={bulk.link}
        onCreate={bulk.linkNew}
      />
      <RecordingExportSheet {...bulk.exporting} />
    </div>
  )
}

interface RowHandlers {
  /** Opens selection with the row selected. */
  onSelect: (view: RecordingView) => void
  onOpenTune: (tuneId: string) => void
  onRetry: (view: RecordingView, kind: 'upload' | 'transcode') => void
}

/** A recording's row on this screen. Memoized, so a new selection renders no row for it. */
const ScreenRow = memo(function ScreenRow({
  view,
  grouped,
  sort,
  selecting,
  actionsFor,
  handlers,
  storage,
  localOnlyRows,
}: {
  view: RecordingView
  /** Under a heading that names its tune. */
  grouped: boolean
  sort: RecordingSort
  selecting: boolean
  actionsFor: (view: RecordingView) => RowAction[]
  handlers: RowHandlers
  storage: StorageUsage | null
  localOnlyRows: ReadonlySet<string> | undefined
}) {
  // Delete alone, on hover and swipe; the row's menu also starts selection with it.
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
          menu: [
            {
              id: 'select',
              label: SELECT,
              icon: ListChecks,
              onAction: () => handlers.onSelect(view),
            },
            ...actions,
          ],
        },
        error: retryKind(view) === 'upload' ? view.file?.error : null,
      }}
      tuneNamedAbove={grouped}
      sort={sort}
      selecting={selecting}
      onOpenTune={!grouped && tuneId ? () => handlers.onOpenTune(tuneId) : undefined}
      onRetry={(kind) => handlers.onRetry(view, kind)}
      playOrigin={RECORDINGS_ROW_ORIGIN}
      pageSource="recordings"
      storage={storage}
      localOnlyRows={localOnlyRows}
    />
  )
})

function sortControl(sort: SortChoice, setSort: (choice: SortChoice) => void) {
  return {
    label: RECORDING_SORT_OPTIONS.labels[sort.sort],
    ascending: !sort.descending,
    spoken: sortControlName(RECORDING_SORT_OPTIONS, sort),
    menu: (trigger: Parameters<typeof Menu>[0]['trigger']) => (
      <Menu
        label={SORT}
        trigger={trigger}
        choiceMode="single"
        items={sortMenuChoices(RECORDING_SORT_OPTIONS, sort).map((choice) => ({
          id: choice.sort,
          label: choice.label,
          description: choice.description,
          checked: choice.checked,
          onAction: () => setSort(choice.next),
        }))}
      />
    ),
  }
}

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
  selection: SelectionRowListProps
  children: ReactNode
}) {
  const id = useId()
  return (
    <section aria-labelledby={id} className="pt-6 first:pt-2">
      <div className="flex min-h-11 items-center">
        <h2 id={id} className="t-heading min-w-0">
          {heading ?? title}
        </h2>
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
  title,
  onOpen,
}: {
  tuneId: string
  title: string
  onOpen: (tuneId: string) => void
}) {
  // The link keeps its address for a new tab or window; a plain click opens it in place.
  const open = (event: MouseEvent) => {
    if (event.defaultPrevented || event.button !== 0) return
    if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return
    event.preventDefault()
    onOpen(tuneId)
  }
  return (
    <Link
      to={tunePath(tuneId)}
      onClick={open}
      className="inline-flex max-w-full items-center gap-1"
    >
      <span className="truncate">{title}</span>
      <ChevronRight className="text-secondary size-5 shrink-0" aria-hidden />
    </Link>
  )
}

/**
 * The screen's audio import: `open` shows the system picker for audio files, unless
 * `refuseAtLimit` answers true, having opened the Plan sheet. Render `input` once, where the
 * screen's buttons that call `open` live.
 */
function useAudioFilePicker({
  onFiles,
  refuseAtLimit,
}: {
  onFiles: (files: File[]) => void
  refuseAtLimit: () => boolean
}): { open: () => void; input: ReactElement } {
  const picker = useRef<HTMLInputElement>(null)
  const open = () => {
    if (!refuseAtLimit()) picker.current?.click()
  }
  // The native picker cannot be styled, so it hides behind the buttons, out of the tab order
  // and the tree, which the buttons already name.
  const input = (
    <input
      ref={picker}
      type="file"
      accept="audio/*"
      multiple
      hidden
      aria-hidden
      tabIndex={-1}
      onChange={(event) => {
        const files = [...(event.target.files ?? [])]
        event.target.value = ''
        if (files.length > 0) onFiles(files)
      }}
    />
  )
  return { open, input }
}
