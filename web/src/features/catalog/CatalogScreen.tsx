import { Ellipsis, ListChecks, Music, Plus, SlidersHorizontal } from 'lucide-react'
import { useMemo, useRef, useState } from 'react'
import type { Key, Selection } from 'react-aria-components'
import { useLocation, useNavigate, useParams } from 'react-router'
import { useDb } from '../../db/DbProvider'
import {
  ADD_TUNE,
  addTypedTitleLabel,
  catalogEmpty,
  SEARCH_TUNES,
  SHOW_ARCHIVED,
  TUNE_LIST,
  SELECT_TUNES,
} from './catalogCopy'
import { CATALOG_SORT_OPTIONS } from './catalogSort'
import { useCatalogScreen } from './useCatalogScreen'
import { usePlayingTune } from '../player/usePlayingTune'
import { useStatusCounts } from './useStatusCounts'
import type { ScanViewOrigin } from '../scans/scanViewLog'
import { useBulkActionsWith, type SelectionContext } from '../selection/useBulkActionsWith'
import { deleteTunesQuestion } from '../tune/deleteTuneQuestion'
import { MORE_ACTIONS } from '../../ui/menuCopy'
import { SORT, sortControlName, sortMenuChoices } from '../../ui/sortCopy'
import { useAction } from '../../ui/useAction'
import { destination } from '../../layout/destinations'
import { sortCommand, useScreenCommand } from '../../app/screenCommands'
import { usePageShown } from '../../app/usePageShown'
import { useFrame } from '../../platform/frame'
import { countTunes } from '../../text/format'
import { useRowScanViewer } from '../scans/useRowScanViewer'
import { applySelection } from '../selection/applySelection'
import { BulkSheets } from '../selection/BulkSheets'
import { SelectionBar } from '../selection/SelectionBar'
import { useScreenSelection, useSelectionReturn } from '../selection/useScreenSelection'
import { RootBar } from '../../layout/RootBar'
import { useCrowdedRootTitle } from '../../layout/useCrowdedRootTitle'
import { ImportSheet } from '../import/ImportSheet'
import { IMPORT_TUNES } from '../import/importCopy'
import { useTuneActions } from '../tune/useTuneActions'
import { useAddTune } from '../tune/useAddTune'
import { newTuneState } from '../tune/newTuneState'
import { NEW_TUNE_PATH } from '../../layout/tuneHome'
import { tunePick } from '../tune/tunePick'
import { Button } from '../../ui/Button'
import { IconButton } from '../../ui/IconButton'
import { useConfirmWithOption } from '../../ui/Confirm'
import { EmptyState, EmptyStateSlot } from '../../ui/EmptyState'
import { ErrorLine } from '../../ui/ErrorLine'
import { ListHeader } from '../../ui/ListHeader'
import { Menu, type MenuEntry } from '../../ui/Menu'
import { RowList } from '../../ui/RowList'
import { AttentionRing } from '../../ui/AttentionRing'
import { FIRST_RUN_MOTION } from '../../theme/motion'
import { ClaimedTip } from '../tips/ClaimedTip'
import { tipRowListNote } from '../tips/tipRowListNote'
import { useTip } from '../tips/useTip'
import { SearchField } from '../../ui/SearchField'
import { useSearchTarget } from '../keyboard/searchTarget'
import { useToast } from '../../ui/Toast'
import { CatalogFilterRow } from './CatalogFilterRow'
import { catalogFiltersShown } from './filters'
import { FiltersBarButton } from '../../ui/FiltersBarButton'
import { filtersLabel } from '../../ui/filterCopy'
import { HiddenMatch, AddTypedTitle } from './AddTypedTitle'
import { TuneRow } from './TuneRow'
import { useHadContent } from '../../ui/useHadContent'
import { useLatest } from '../../ui/useLatest'
import type { CatalogEntry } from '../../db/types'

const CATALOG_CONTEXT: SelectionContext = { kind: 'catalog' }
const CATALOG_ROW: ScanViewOrigin = { context: 'row' }

const CATALOG = destination('catalog')

/** The catalog's list column: its bar buttons, search, count and sort, and the tune rows. */
export function CatalogScreen() {
  const db = useDb()
  const tuneActions = useTuneActions()
  const navigate = useNavigate()
  const { tuneId } = useParams()
  const { pathname } = useLocation()
  const frame = useFrame()
  const wide = frame === 'wide'
  const confirm = useConfirmWithOption()
  const toast = useToast()
  const { error, run } = useAction()
  const statusCounts = useStatusCounts()
  const playingTune = usePlayingTune()
  const titleRef = useRef<HTMLHeadingElement>(null)
  const searchRef = useRef<HTMLInputElement>(null)
  useSearchTarget(searchRef)
  const [importing, setImporting] = useState(false)

  // The one row whose title morphs into the page title. A transition name must be unique on
  // the page, every other row's title would also move, and on wide the list stays beside the
  // page, so only a row opened off wide carries it.
  const [opening, setOpening] = useState<string | null>(null)
  const openTune = (id: string) => {
    setOpening(id)
    void navigate(`${CATALOG.root}/${id}`, { state: tunePick() })
  }
  const addTune = useAddTune()
  const addNewTune = () => void navigate(NEW_TUNE_PATH, { state: newTuneState('catalog') })
  const addFromSearch = (title: string) =>
    run(async () => {
      const id = await addTune({ title, source: 'search' })
      openTune(id)
    })
  const screen = useCatalogScreen({
    onOpenTune: openTune,
    onCreate: addFromSearch,
  })
  const {
    ready,
    entries,
    instruments,
    tunes,
    countLabel,
    counts,
    effectiveFilters,
    setFilters,
    filterError,
    facets,
    visibleFacets,
    missingOptions,
    sheet,
    query,
    setQuery,
    searchOutcome: outcome,
    submit,
    createFromSearch,
    sort,
    setSort,
    announcement,
    refreshQuery,
  } = screen
  const hadTunes = useHadContent(ready && tunes.length > 0)
  const hadNoTunes = useHadContent(ready && tunes.length === 0)
  const scans = useRowScanViewer(CATALOG_ROW)
  const visibleIds = useMemo(() => tunes.map((entry) => entry.tune.id), [tunes])
  const selection = useScreenSelection(visibleIds)
  const { moreRef, rowsRef, fromMore, fromRow, restore } = useSelectionReturn(selection)
  const selecting = selection.active
  const { isSelected } = selection.selection
  const selectedEntries = useMemo(
    () => tunes.filter((entry) => isSelected(entry.tune.id)),
    [tunes, isSelected],
  )
  const bulk = useBulkActionsWith({
    entries: selectedEntries,
    context: CATALOG_CONTEXT,
    onExit: selection.exit,
    confirm,
    toast: toast.show,
  })

  // Another screen can clear the search on its way here, such as a stats value opening the
  // catalog filtered by it, while this list stayed mounted.
  usePageShown(refreshQuery)

  const phone = frame === 'phone'
  const [sheetOpen, setSheetOpen] = useState(false)
  const filtersShown = phone && catalogFiltersShown(ready, counts, sheet.count)
  // A narrow phone keeps the title whole by moving Filters into More.
  const filtersInMore = useCrowdedRootTitle(titleRef, filtersShown && !selecting)
  const barFilters = filtersShown && !filtersInMore
  const filtersButtonShown = phone ? barFilters : catalogFiltersShown(ready, counts, sheet.count)
  const filtersRef = useRef<HTMLButtonElement>(null)

  const tuneActionsTip = useTip('tune_actions', {
    ready: ready && tunes.length > 0 && !selecting,
  })
  const archivedTip = useTip('archived_tunes', { ready: filtersButtonShown && !selecting })
  // The slide shows what a swipe does, so only a finger gets it.
  const revealsFirstRowActions = tuneActionsTip.show && tuneActionsTip.input === 'touch'

  const openFound = (id: string) => {
    screen.endSearch()
    openTune(id)
  }

  // Between tunes the page replaces the one before, so walking the rows with the arrows does
  // not leave an entry in history for every tune passed.
  const choose = (keys: 'all' | Set<Key>) => {
    if (keys === 'all') return
    const [key] = keys
    if (key === undefined || key === tuneId) return
    screen.endSearch()
    void navigate(`${CATALOG.root}/${String(key)}`, {
      replace: tuneId !== undefined,
      state: tunePick(),
    })
  }

  const confirmDelete = async (entry: CatalogEntry) => {
    const { confirmed, optionSelected } = await confirm(await deleteTunesQuestion(db, [entry]))
    if (!confirmed) return
    // An open tune's page leaves on its own once the tune is gone.
    run(() => tuneActions.remove(entry.tune.id, { deleteRecordings: optionSelected }))
  }

  // One set of row handlers for the life of the screen, reading the latest render through a
  // ref, so the memoized rows re-render only when their own props change.
  const rowActionsRef = useLatest({
    edit: (entry: CatalogEntry) => openTune(entry.tune.id),
    archive: (entry: CatalogEntry, archived: boolean) =>
      run(() =>
        tuneActions.archive({ tuneId: entry.tune.id, userTuneId: entry.userTune.id }, archived),
      ),
    remove: (entry: CatalogEntry) => void confirmDelete(entry),
    select: (entry: CatalogEntry) => fromRow(entry.tune.id),
    viewScans: (entry: CatalogEntry) => scans.open(entry.tune.id),
  })
  const rowActions = useMemo(
    () => ({
      onEdit: (entry: CatalogEntry) => rowActionsRef.current.edit(entry),
      onArchive: (entry: CatalogEntry, archived: boolean) =>
        rowActionsRef.current.archive(entry, archived),
      onDelete: (entry: CatalogEntry) => rowActionsRef.current.remove(entry),
      onSelect: (entry: CatalogEntry) => rowActionsRef.current.select(entry),
      onViewScans: (entry: CatalogEntry) => rowActionsRef.current.viewScans(entry),
    }),
    [rowActionsRef],
  )

  const more: MenuEntry[] = [
    ...(filtersInMore
      ? [
          {
            id: 'filters',
            label: filtersLabel(sheet.count),
            icon: SlidersHorizontal,
            onAction: () => setSheetOpen(true),
          },
        ]
      : []),
    { id: 'select', label: SELECT_TUNES, icon: ListChecks, onAction: fromMore },
    {
      id: 'archived',
      label: SHOW_ARCHIVED,
      checked: effectiveFilters.archived,
      onAction: () => void setFilters({ archived: !effectiveFilters.archived }),
    },
  ]

  // Off wide a tune page covers the list, so its commands go with it.
  const listShown = wide || (tuneId === undefined && pathname !== NEW_TUNE_PATH)
  useScreenCommand(
    { id: 'selectTunes', label: SELECT_TUNES, run: fromMore },
    listShown && !selecting,
  )
  useScreenCommand(
    sortCommand(CATALOG_SORT_OPTIONS, sort, setSort),
    listShown && !selecting && ready && tunes.length > 0,
  )

  const empty = catalogEmpty(entries.length, query, outcome)
  const ascending = !sort.descending

  const rows = tunes.map((entry, index) => (
    <TuneRow
      key={entry.tune.id}
      entry={entry}
      instruments={instruments}
      onEdit={rowActions.onEdit}
      onArchive={rowActions.onArchive}
      onDelete={rowActions.onDelete}
      onSelect={rowActions.onSelect}
      onViewScans={screen.tunesWithScans.has(entry.tune.id) ? rowActions.onViewScans : undefined}
      selecting={selecting}
      opening={!wide && entry.tune.id === opening}
      playing={entry.tune.id === playingTune}
      revealHint={index === 0 && revealsFirstRowActions}
    />
  ))
  // In the list under the first row, so the rows below make room as it enters.
  if (tunes.length > 0 && tuneActionsTip.present) {
    rows.splice(
      1,
      0,
      tipRowListNote({
        name: 'tune_actions',
        tip: tuneActionsTip,
        returnFocusRowKey: tunes[0]?.tune.id,
      }),
    )
  }

  return (
    <>
      <RootBar
        title={CATALOG.label}
        titleRef={titleRef}
        selection={
          selecting ? (
            <SelectionBar
              selection={selection}
              noun={countTunes}
              buttons={bulk.buttons}
              error={bulk.error}
              restoreFocus={restore}
              inRootBar={phone}
            />
          ) : undefined
        }
        actions={
          <>
            <IconButton icon={Plus} label={ADD_TUNE} onPress={addNewTune} />
            {barFilters && (
              <AttentionRing
                active={archivedTip.show}
                repeats={FIRST_RUN_MOTION.filtersPulseRepeats}
              >
                <FiltersBarButton
                  ref={filtersRef}
                  count={sheet.count}
                  onPress={() => setSheetOpen(true)}
                />
              </AttentionRing>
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
            label={SEARCH_TUNES}
            value={query}
            onChange={setQuery}
            onSubmit={() => {
              if (submit()?.kind === 'blur') searchRef.current?.blur()
            }}
          />
        }
      />
      <CatalogFilterRow
        ready={ready}
        filters={effectiveFilters}
        facets={facets}
        visible={visibleFacets}
        missing={missingOptions}
        counts={counts}
        sheet={sheet}
        statusCounts={statusCounts}
        showsStatus={phone}
        filtersInBar={phone}
        title={titleRef}
        sheetOpen={sheetOpen}
        onSheetOpenChange={setSheetOpen}
        onChange={(patch) => void setFilters(patch)}
        filtersRef={filtersRef}
        filtersPulse={archivedTip.show}
      />
      <ErrorLine error={filterError} place="bar" />
      <ErrorLine error={error} place="bar" />
      {ready && (
        <>
          <ClaimedTip
            name="archived_tunes"
            tip={archivedTip}
            returnFocusRef={filtersRef}
            className="mx-4 my-2"
          />
          {counts.all > 0 && (
            <ListHeader
              count={countLabel}
              sort={
                tunes.length === 0
                  ? undefined
                  : {
                      label: CATALOG_SORT_OPTIONS.labels[sort.sort],
                      ascending,
                      spoken: sortControlName(CATALOG_SORT_OPTIONS, sort),
                      menu: (trigger) => (
                        <Menu
                          label={SORT}
                          trigger={trigger}
                          choiceMode="single"
                          items={sortMenuChoices(CATALOG_SORT_OPTIONS, sort).map((choice) => ({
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
            />
          )}
          <EmptyStateSlot show={tunes.length === 0 && empty.noTunes}>
            <EmptyState
              key="no-tunes"
              arriving={hadTunes}
              icon={Music}
              title={empty.title}
              hint={empty.hint}
              placeholder="tune"
              action={
                <div className="flex items-center gap-2">
                  <Button variant="primary" label={ADD_TUNE} onPress={addNewTune} />
                  <Button variant="text" label={IMPORT_TUNES} onPress={() => setImporting(true)} />
                </div>
              }
            />
          </EmptyStateSlot>
          {tunes.length === 0 && !empty.noTunes && (
            <EmptyState
              arriving={hadTunes}
              icon={Music}
              title={empty.title}
              hint={empty.hint}
              action={
                outcome.kind === 'create' ? (
                  <div className="flex flex-col items-center gap-2">
                    <HiddenMatch outcome={outcome} onOpen={openFound} />
                    <Button
                      variant="primary"
                      label={addTypedTitleLabel(outcome)}
                      onPress={() => createFromSearch()}
                    />
                  </div>
                ) : null
              }
            />
          )}
          {tunes.length > 0 && (
            <div ref={rowsRef} className="contents">
              <RowList
                label={TUNE_LIST}
                arriving={hadNoTunes}
                virtualized="page"
                {...(selecting
                  ? {
                      selectionMode: 'multiple',
                      selectionBehavior: 'toggle',
                      selectedKeys: new Set(selection.selected),
                      onSelectionChange: (keys: Selection) => applySelection(selection, keys),
                    }
                  : {
                      // Selection follows focus only once a tune is open, so tabbing into the
                      // list never opens one; until then Enter or a click opens a tune as the
                      // row's action, as `RowList` says.
                      selectionMode: wide && tuneId ? 'single' : 'none',
                      selectionBehavior: 'replace',
                      disallowEmptySelection: true,
                      selectedKeys: new Set(tuneId ? [tuneId] : []),
                      onSelectionChange: choose,
                      onAction: wide && tuneId ? undefined : (key: Key) => openFound(String(key)),
                    })}
              >
                {rows}
              </RowList>
              <HiddenMatch outcome={outcome} onOpen={openFound} />
              <AddTypedTitle outcome={outcome} onCreate={createFromSearch} />
            </div>
          )}
        </>
      )}
      <BulkSheets
        actions={bulk}
        entries={selectedEntries}
        context={CATALOG_CONTEXT}
        instruments={instruments}
      />
      <p className="sr-only" aria-live="polite">
        {announcement}
      </p>
      <ImportSheet open={importing} entry="empty_catalog" onClosed={() => setImporting(false)} />
      {scans.viewer}
    </>
  )
}
