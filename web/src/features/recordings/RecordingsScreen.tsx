import { AudioLines, Ellipsis, FileDown, ListChecks, SlidersHorizontal, X } from 'lucide-react'
import {
  memo,
  useEffect,
  useMemo,
  useRef,
  useState,
  type ReactElement,
  type ReactNode,
} from 'react'
import { useNavigate, useParams } from 'react-router'
import { NOTHING_MATCHES } from '../catalog/catalogCopy'
import type { SortChoice } from './arrangeRecordings'
import {
  IMPORT_AUDIO,
  NO_RECORDINGS_HINT,
  NO_RECORDINGS_TITLE,
  SEARCH_RECORDINGS,
  SELECT_RECORDINGS,
  withoutLocationLabel,
} from './recordingsCopy'
import { countRecordings } from '../../text/format'
import { RECORDING_SORT_OPTIONS } from './sortCopy'
import type { RecordingsScreen as RecordingsScreenState } from './useRecordingsScreen'
import { useRecordingBulkActions } from './useRecordingBulkActions'
import { LinkToTuneSheet } from './LinkToTuneSheet'
import { RecordingExportSheet } from './export/RecordingExportSheet'
import { SelectionBar } from '../selection/SelectionBar'
import { useScreenSelection, useSelectionList } from '../selection/useScreenSelection'
import { FILTERS, filtersLabel, removeFilterLabel } from '../../ui/filterCopy'
import { SORT, sortControlName, sortMenuChoices } from '../../ui/sortCopy'
import { useFileDrop } from '../../ui/useFileDrop'
import { useFocusFallback } from '../../ui/useFocusFallback'
import { focusPaneTarget } from '../../ui/paneFocus'
import { ShownScope } from '../../ui/ShownScope'
import { destination } from '../../layout/destinations'
import { sortCommand, useScreenCommand } from '../../app/screenCommands'
import { useStampedDensity } from '../../platform/density'
import { useFrame } from '../../platform/frame'
import { RootBar } from '../../layout/RootBar'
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
import { PlaceSection } from './map/PlaceSection'
import { RecordingsMapPane } from './map/RecordingsMapPane'
import type { MapPlaces } from './map/useMapPlaces'
import { ViewSwitch } from './map/ViewSwitch'
import { WithoutLocationLabel } from './map/WithoutLocationLabel'
import { useListScroll } from './map/useListScroll'
import { RecordingGroups } from './RecordingGroups'
import { RecordingsFilterSheet } from './RecordingsFilterSheet'
import { usePane, usePaneHeight } from '../../layout/pane'
import {
  useRecordingsView,
  withRecordingsView,
  type RecordingsView,
} from '../../layout/recordingsView'
import {
  ANY_PICK,
  RECORDINGS_FILTER_FIELDS,
  recordingsFilterTokenLabel,
  recordingsFilterTokenName,
} from './recordingsFilters'
import { StorageSummary } from './StorageSummary'
import { useShownLength } from '../../ui/useElementSize'
import { useHadContent } from '../../ui/useHadContent'
import { holdMapNarrowing } from '../../ui/mapRegionSession'
import { useRecordingLimitGate } from '../plan/useRecordingLimitGate'
import { useRecordPulseOnFirstVisit } from '../../app/recordPulse'

const RECORDINGS = destination('recordings')

/** The name of the row that holds the recordings' set filters. */
export const RECORDINGS_FILTER_ROW = 'Filter recordings'

const tunePath = (tuneId: string, view: RecordingsView) =>
  withRecordingsView(`${RECORDINGS.root}/${tuneId}`, view)

/**
 * Every recording, unfiled first and then filed, with Import as the bar's button, search and the
 * filters to narrow, and the account's storage at the foot. Files dropped on the column
 * on pointer import as unfiled recordings. A control shows the map of where the recordings were
 * made: in place of the list in one column, else beside it, where an open place's recordings take
 * the list's place.
 */
export function RecordingsScreen({
  screen,
  mapPlaces,
  mapColumn,
  toolbar,
  isPageOpen,
}: {
  screen: RecordingsScreenState
  mapPlaces: MapPlaces
  /** The column beside the list that the map fills, or null where the list's column shows it. */
  mapColumn: HTMLElement | null
  /** Over a map beside a phone's list, takes the screen's buttons. Null in every other layout. */
  toolbar: HTMLElement | null
  /** Whether a tune's or a recording's page is open, which covers the map. */
  isPageOpen: boolean
}) {
  const navigate = useNavigate()
  const { tuneId: openTuneId } = useParams()
  const pointer = useStampedDensity() === 'pointer'
  const [view, setView] = useRecordingsView()
  const isMapBeside = mapColumn !== null
  const chooseView = (next: RecordingsView) => {
    // The map takes the place of a page, and Back returns to that page.
    if (next === 'map' && isMapBeside && isPageOpen) {
      void navigate(withRecordingsView(RECORDINGS.root, next))
    } else setView(next)
  }
  // Between tunes the page replaces the one before, so opening one tune after another does
  // not leave an entry in history for each.
  const openTune = (tuneId: string) => {
    if (tuneId === openTuneId) return
    void navigate(tunePath(tuneId, view), {
      replace: openTuneId !== undefined,
      state: tunePick(),
    })
  }
  const confirm = useConfirm()
  const toast = useToast()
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
  const frame = useFrame()
  const phone = frame === 'phone'
  const hasViews = ready && screen.total > 0
  // One selection over both sections, so a selection can span the unfiled and the filed.
  const visibleIds = useMemo(() => listedViews.map((view) => view.recording.id), [listedViews])
  const selection = useScreenSelection(visibleIds)
  const selecting = selection.active
  const isMapChosen = hasViews && view === 'map'
  // Selection is the list's alone, so in one column the list shows while selecting.
  const showsMap = isMapChosen && !isMapBeside && !selecting
  // A phone held sideways has no room for a place under the list's controls.
  const isSideways = isMapBeside && toolbar !== null
  const placeBeside = isMapChosen && isMapBeside && !selecting ? mapPlaces.open : null
  const isListInView = !showsMap && placeBeside === null
  const isListCovered = isSideways && placeBeside !== null
  const countLeadsToUnlocated = showsMap || (isSideways && !selecting)
  const hasShownList = useHadContent(isListInView)
  const nothingMatches = screen.total > 0 && screen.listed === 0
  const isMapInView = (isMapBeside ? isMapChosen && !isPageOpen : showsMap) && !nothingMatches
  // Never undone, so changing back to the map does not start another one.
  const hasShownMap = useHadContent(isMapInView && !isPageOpen)
  const narrowing = JSON.stringify([screen.query, screen.filters])
  // The map hides while nothing matches, so it cannot record the change itself.
  const hasNoPins = isMapChosen && mapPlaces.isRead && mapPlaces.places.length === 0
  useEffect(() => {
    if (hasNoPins) holdMapNarrowing(narrowing)
  }, [hasNoPins, narrowing])
  // While no recording at all has a location, a count of those without says nothing.
  const lacksLocations = !screen.hasLocations && mapPlaces.places.length === 0
  const withoutLocation = lacksLocations ? 0 : mapPlaces.withoutLocation
  const filtersClosed = useFocusFallback(titleRef, {
    controls: {
      filters: screen.showsFilters,
      withoutLocation: countLeadsToUnlocated && withoutLocation > 0,
      ...Object.fromEntries(tokens.map((token) => [`token:${token.field}`, true])),
    },
    trigger: screen.showsFilters,
    sheetOpen: filtersOpen,
  })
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
  const setCount = screen.setCount
  const listShown = frame === 'wide' || openTuneId === undefined
  const commandsShown = listShown && !showsMap && !selecting && ready && screen.listed > 0
  useScreenCommand(
    { id: 'selectRecordings', label: SELECT_RECORDINGS, run: fromMore },
    // A place's rows are not the list's, so it has no Select, More's only command.
    commandsShown && isListInView,
  )
  useScreenCommand(sortCommand(RECORDING_SORT_OPTIONS, sort, screen.setSort), commandsShown)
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

  const listSort = sortControl(sort, screen.setSort)
  const groupProps = {
    sort: sort.sort,
    tunePath: (tuneId: string) => tunePath(tuneId, view),
    actionsFor,
    onOpenTune: openTune,
    onRetry: retry,
  }
  const placeRef = useRef<HTMLElement>(null)
  const placeTitleRef = useRef<HTMLHeadingElement>(null)
  const placeRows = mapPlaces.openArrangement && (
    <RecordingGroups {...mapPlaces.openArrangement} {...groupProps} source="recordings_map" />
  )
  const openPlace: MapPlaces['setOpen'] = (place) => {
    // The place takes the list's place, and the rows selected in it go out of view.
    if (place && selecting) selection.exit()
    mapPlaces.setOpen(place)
  }
  const startListAtTop = useListScroll(usePane()?.scroller, {
    isListShown: !showsMap,
    isPlaceShown: placeBeside !== null,
  })
  const showWithoutLocation = () => {
    startListAtTop()
    screen.setFilters({ location: { kind: 'not_set' } })
    setView('list')
  }
  // A page over the list hides its pane, and the map must come back at the size it had.
  const paneHeight = useShownLength(usePaneHeight())

  return (
    <div
      {...drop.handlers}
      className="flex min-h-full flex-col"
      // The map fills what the pane has left, short of the padding that clears the floating bars.
      style={showsMap ? { minHeight: `calc(${paneHeight}px - var(--float-clearance))` } : undefined}
    >
      <RootBar
        title={RECORDINGS.label}
        titleRef={titleRef}
        smallTitle={showsMap}
        toolbar={toolbar}
        isCovered={isListCovered}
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
            {isListInView && (
              <Menu
                label={MORE_ACTIONS}
                trigger={<IconButton ref={moreRef} icon={Ellipsis} label={MORE_ACTIONS} />}
                items={more}
              />
            )}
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
      {hasViews && (
        // Its space stays while selecting, so no row moves.
        <div hidden={isListCovered} className={`px-4 pb-2 ${selecting ? 'invisible' : ''}`}>
          <ViewSwitch view={view} onChange={chooseView} />
        </div>
      )}
      {screen.showsFilters && (!phone || filterSet) && !isListCovered && (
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
              isMasked={token.field === 'location'}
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
          {screen.countLabel !== null && placeBeside === null && (
            <ListHeader
              count={screen.countLabel}
              sort={screen.listed === 0 || showsMap || isSideways ? undefined : listSort}
              trailing={
                countLeadsToUnlocated &&
                withoutLocation > 0 && (
                  <WithoutLocationButton count={withoutLocation} onPress={showWithoutLocation} />
                )
              }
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
          {nothingMatches && (
            <EmptyState arriving={hadRecordings} icon={AudioLines} title={NOTHING_MATCHES} />
          )}
          {hasShownMap && (
            <RecordingsMapPane
              mapColumn={mapColumn}
              shown={isMapInView}
              lacksLocations={lacksLocations}
              withoutLocation={isSideways ? 0 : withoutLocation}
              toolbar={toolbar}
              onShowWithoutLocation={() => {
                showWithoutLocation()
                // Its button hides with the map.
                if (titleRef.current) focusPaneTarget(titleRef.current)
              }}
              mapPlaces={{ ...mapPlaces, setOpen: openPlace }}
              narrowing={narrowing}
              sort={phone ? undefined : listSort}
              titleRef={titleRef}
              placeRef={placeRef}
              placeTitleRef={placeTitleRef}
              rows={placeRows}
            />
          )}
          {placeBeside && (
            <PlaceSection
              ref={placeRef}
              titleRef={placeTitleRef}
              place={placeBeside}
              sort={isSideways ? undefined : listSort}
              onClose={() => mapPlaces.setOpen(null)}
            >
              {placeRows}
            </PlaceSection>
          )}
          {screen.total > 0 && hasShownList && (
            // Mounted under the map or an open place, so the list comes back as it was.
            <div hidden={!isListInView}>
              <ShownScope shown={isListInView}>
                <StillWhileHidden isShown={isListInView}>
                  {screen.listed > 0 && (
                    <div ref={rowsRef} className={`px-4 ${hadNoRecordings ? 'arrive' : ''}`}>
                      <RecordingGroups
                        unfiled={unfiled}
                        filed={filed}
                        {...groupProps}
                        source="recordings"
                        selecting={selecting}
                        selection={rowListProps}
                        onSelect={fromRow}
                      />
                    </div>
                  )}
                  <StorageSummary />
                </StillWhileHidden>
              </ShownScope>
            </div>
          )}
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

/** Keeps `children` as last shown while hidden, so a hidden list never renders under the map. */
const StillWhileHidden = memo(
  function StillWhileHidden({ children }: { isShown: boolean; children: ReactNode }) {
    return children
  },
  (_, next) => !next.isShown,
)

/** The way from the map to the recordings it cannot show. */
function WithoutLocationButton({ count, onPress }: { count: number; onPress: () => void }) {
  return (
    <div className="-me-2.5 flex min-w-0">
      <Button
        size="compact"
        label={withoutLocationLabel(count)}
        shownLabel={
          <WithoutLocationLabel count={count} className="text-secondary text-end font-normal" />
        }
        onPress={onPress}
      />
    </div>
  )
}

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
