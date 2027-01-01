import { Ellipsis, ListChecks, ListMusic, Plus } from 'lucide-react'
import { useEffect, useMemo, useState } from 'react'
import type { Key } from 'react-aria-components'
import { useNavigate, useParams } from 'react-router'
import type { Instrument } from '../../api/vocabulary'
import { listTunePath } from '../../layout/tuneHome'
import { SHOW_ARCHIVED, TUNE_LIST, SELECT_TUNES } from '../catalog/catalogCopy'
import {
  ADD_TUNES,
  ALL_ARCHIVED_HINT,
  ALL_ARCHIVED_TITLE,
  EMPTY_LIST_HINT,
  EMPTY_LIST_TITLE,
  LIST_GONE,
} from './listsCopy'
import type { ListItemView } from './useLists'
import { useListScreen } from './useListScreen'
import { useListSelection } from './useListSelection'
import { useListTunes, type ListTunes as ListTunesState } from './useListTunes'
import { DELETING } from '../../ui/confirmCopy'
import { MORE_ACTIONS } from '../../ui/menuCopy'
import { useLatest } from '../../ui/useLatest'
import { useLeaveTo } from '../../layout/backHistory'
import { useScreenCommand } from '../../app/screenCommands'
import { destination } from '../../layout/destinations'

import { useFrame } from '../../platform/frame'
import { countTunes } from '../../text/format'
import { useRowScanViewer } from '../scans/useRowScanViewer'
import { BulkSheets } from '../selection/BulkSheets'
import { SelectionBar } from '../selection/SelectionBar'
import {
  useSelectionList,
  useSelectionShell,
  type SelectionRowListProps,
} from '../selection/useScreenSelection'
import { ColumnTitle } from '../../layout/ColumnTitle'
import { BackLink, PaneBar } from '../../layout/PaneBar'
import { tunePick } from '../tune/tunePick'
import { Button } from '../../ui/Button'
import { IconButton } from '../../ui/IconButton'
import { useConfirmWithOption } from '../../ui/Confirm'
import { EmptyState } from '../../ui/EmptyState'
import { ErrorLine } from '../../ui/ErrorLine'
import { Menu, type MenuEntry } from '../../ui/Menu'
import { useReorderAnnouncer } from '../../ui/reorder'
import { RowList } from '../../ui/RowList'
import { menuEntries } from '../../ui/sharedActions'
import { useToast } from '../../ui/Toast'
import { useFailureReport } from '../../ui/useFailureReport'
import { ListNameSheet } from './ListNameSheet'
import { ListPlayRow } from './ListPlayRow'
import { ListTuneRow } from './ListTuneRow'
import { usePlayer } from '../player/usePlayer'
import { useListRowSources } from './useListRowSource'
import { AddTunesSheet } from './AddTunesSheet'
import { useHadContent } from '../../ui/useHadContent'
import { tipRowListNote } from '../tips/tipRowListNote'
import { useTip } from '../tips/useTip'

const LISTS = destination('lists')
const NO_ITEMS: readonly ListItemView[] = []

/**
 * One list in the content column: its name as the title, Add tunes and More over it, and its
 * tunes in order. A tune opens in the detail column on wide and pushes on phone and split.
 */
export function ListPage({ listId }: { listId: string }) {
  const { tuneId } = useParams()
  const wide = useFrame() === 'wide'
  const confirmWithOption = useConfirmWithOption()
  const toast = useToast()
  const leaveTo = useLeaveTo()
  const screen = useListScreen(listId, {
    confirm: confirmWithOption,
    leave: () => leaveTo(LISTS.root),
  })
  const { list, items, deletingName, showArchived, instruments, notFound, error, setError } = screen
  const reportFailure = useFailureReport(setError)
  const openPicker = () => {
    setError(null)
    screen.setPicking(true)
  }
  const { announce, region } = useReorderAnnouncer()
  const loaded = Boolean(list && items && showArchived !== undefined && instruments !== undefined)
  const hadTunes = useHadContent(loaded && screen.emptyKind === null)
  const hadNoTunes = useHadContent(loaded && screen.emptyKind !== null)
  // Read here rather than by the rows, since the selection made over them dresses this page's
  // bar.
  const tunes = useListTunes({
    listId,
    items: items ?? NO_ITEMS,
    showArchived: showArchived ?? false,
    onMoveStart: () => setError(null),
    onError: setError,
  })
  const selecting = useListSelection({
    listId,
    listName: list?.name ?? '',
    items: items ?? NO_ITEMS,
    visible: tunes.visible,
    confirm: confirmWithOption,
    toast: toast.show,
  })
  const { mode } = selecting
  useSelectionShell(mode)
  const openItemId = tunes.visible.find((view) => view.tune.id === tuneId)?.item.id ?? null
  const { moreRef, rowsRef, fromMore, fromRow, restore, rowListProps } = useSelectionList(mode, {
    buttons: selecting.bulk.buttons,
    openId: openItemId,
  })

  // Off wide a tune page covers the list, so a list gone under it leaves once it shows again.
  const shown = wide || tuneId === undefined
  const goneRef = useLatest(() => {
    toast.show(LIST_GONE)
    leaveTo(LISTS.root)
  })
  useEffect(() => {
    if (notFound && shown) goneRef.current()
  }, [notFound, shown, goneRef])

  const title = list?.name ?? deletingName ?? (notFound ? LIST_GONE : '')

  useScreenCommand(
    { id: 'selectTunes', label: SELECT_TUNES, run: fromMore },
    shown && !mode.active && Boolean(list) && screen.settingsRead,
  )

  const more: MenuEntry[] = [
    { id: 'select', label: SELECT_TUNES, icon: ListChecks, onAction: fromMore },
    ...menuEntries(screen.menuItems({})),
  ]

  return (
    <>
      {mode.active ? (
        <SelectionBar
          selection={mode}
          noun={countTunes}
          buttons={selecting.bulk.buttons}
          error={selecting.bulk.error}
          restoreFocus={restore}
        />
      ) : (
        <PaneBar
          title={title}
          leading={<BackLink to={LISTS.root} label={LISTS.label} />}
          trailing={
            // The menu's words state the archived setting, so the menu items wait until it is read.
            list &&
            screen.settingsRead && (
              <>
                <IconButton icon={Plus} label={ADD_TUNES} onPress={openPicker} />
                <Menu
                  label={MORE_ACTIONS}
                  trigger={<IconButton ref={moreRef} icon={Ellipsis} label={MORE_ACTIONS} />}
                  items={more}
                />
              </>
            )
          }
        />
      )}
      <ColumnTitle title={title} />
      {list && tunes.visible.length > 0 && (
        // Keeps its place while selecting, so the rows under it stay still.
        <div inert={mode.active} className={mode.active ? 'invisible' : undefined}>
          <ListPlayRow listId={list.id} rows={tunes.visible} onError={setError} />
        </div>
      )}
      {deletingName !== null && (
        <p role="status" className="t-secondary text-secondary px-4 pb-2">
          {DELETING}
        </p>
      )}
      <ErrorLine error={error} place="bar" />
      {notFound && <EmptyState icon={ListMusic} title={LIST_GONE} />}
      {list && items && showArchived !== undefined && instruments !== undefined && (
        <>
          {screen.emptyKind === 'empty' ? (
            <EmptyState
              arriving={hadTunes}
              icon={ListMusic}
              title={EMPTY_LIST_TITLE}
              hint={EMPTY_LIST_HINT}
              action={<Button variant="primary" label={ADD_TUNES} onPress={openPicker} />}
            />
          ) : screen.emptyKind === 'allArchived' ? (
            <EmptyState
              arriving={hadTunes}
              icon={ListMusic}
              title={ALL_ARCHIVED_TITLE}
              hint={ALL_ARCHIVED_HINT}
              action={
                <Button
                  variant="primary"
                  label={SHOW_ARCHIVED}
                  // The archived tunes replacing this empty state confirm it.
                  showDone={false}
                  onPress={() => screen.setShowArchived(true)}
                />
              }
            />
          ) : (
            <div ref={rowsRef} className="contents">
              <ListTunes
                listId={list.id}
                tunes={tunes}
                selection={rowListProps}
                instruments={instruments}
                tuneId={tuneId}
                openItemId={openItemId}
                wide={wide}
                onRemove={(view) => void screen.remove(view)}
                onSelect={(view) => fromRow(view.item.id)}
                announce={announce}
                arriving={hadNoTunes}
              />
            </div>
          )}
          <AddTunesSheet
            listId={list.id}
            taken={screen.taken}
            isOpen={screen.picking}
            onOpenChange={screen.setPicking}
            report={reportFailure}
          />
          <BulkSheets
            actions={selecting.bulk}
            context={selecting.context}
            instruments={instruments}
          />
        </>
      )}
      <ListNameSheet target={screen.naming} onClose={() => screen.setNaming(null)} />
      {region}
    </>
  )
}

/**
 * The list's rows, mounted once the list has read, so the rows can reorder from their first
 * render.
 */
function ListTunes({
  listId,
  tunes,
  selection,
  instruments,
  tuneId,
  openItemId,
  wide,
  onRemove,
  onSelect,
  announce,
  arriving,
}: {
  listId: string
  tunes: ListTunesState
  selection: SelectionRowListProps
  instruments: ReadonlySet<Instrument>
  /** The tune open beside or over the list. */
  tuneId: string | undefined
  /** That tune's row, or null when the list does not show it. */
  openItemId: string | null
  wide: boolean
  onRemove: (view: ListItemView) => void
  onSelect: (view: ListItemView) => void
  announce: (text: string) => void
  /** Fades in, since the rows took the place of an empty state. */
  arriving: boolean
}) {
  const navigate = useNavigate()
  const { visible } = tunes
  const selecting = selection.selectionMode === 'multiple'
  // The one row whose title morphs into the page title, as in the catalog: off wide only,
  // since on wide the list stays beside the page.
  const [opening, setOpening] = useState<string | null>(null)
  const scans = useRowScanViewer({ context: 'list', listId })
  const player = usePlayer()
  const sources = useListRowSources(
    visible,
    player.item?.kind === 'recording' ? player.item.id : null,
  )

  useEffect(() => {
    if (tunes.announcement) announce(tunes.announcement)
  }, [tunes.announcement, announce])

  const orderTip = useTip('list_order', { ready: visible.length > 1 && !selecting })

  const open = (view: ListItemView, replace = false) => {
    setOpening(view.item.id)
    void navigate(listTunePath(listId, view.tune.id), { replace, state: tunePick() })
  }
  // One set of row handlers for the life of the list, reading the latest render through a ref,
  // so the memoized rows re-render only when their own props change.
  const rowActionsRef = useLatest({
    edit: (view: ListItemView) => open(view),
    remove: onRemove,
    select: onSelect,
    viewScans: (view: ListItemView) => scans.open(view.tune.id),
  })
  const rowActions = useMemo(
    () => ({
      onEdit: (view: ListItemView) => rowActionsRef.current.edit(view),
      onRemove: (view: ListItemView) => rowActionsRef.current.remove(view),
      onSelect: (view: ListItemView) => rowActionsRef.current.select(view),
      onViewScans: (view: ListItemView) => rowActionsRef.current.viewScans(view),
    }),
    [rowActionsRef],
  )
  const byKey = (key: Key) => visible.find((view) => view.item.id === String(key))

  // Between tunes the page replaces the one before, so walking the rows with the arrows does
  // not leave an entry in history for every tune passed.
  const choose = (keys: 'all' | Set<Key>) => {
    if (keys === 'all') return
    const [key] = keys
    const view = key === undefined ? undefined : byKey(key)
    if (!view || view.tune.id === tuneId) return
    open(view, tuneId !== undefined)
  }

  return (
    <>
      <RowList
        label={TUNE_LIST}
        arriving={arriving}
        {...(selecting
          ? undefined
          : {
              // Selection follows focus only once a tune is open, so tabbing into the list never
              // opens one; until then Enter or a click opens a tune as the row's action, as
              // `RowList` says.
              selectionMode: wide && tuneId ? 'single' : 'none',
              selectionBehavior: 'replace',
              disallowEmptySelection: true,
              selectedKeys: new Set(openItemId === null ? [] : [openItemId]),
              onSelectionChange: choose,
              onAction:
                wide && tuneId
                  ? undefined
                  : (key: Key) => {
                      const view = byKey(key)
                      if (view) open(view)
                    },
            })}
        {...selection}
        // Paused while selecting: a drag of one of several selected rows has no single place to go.
        onReorder={
          selecting
            ? undefined
            : (key, toIndex) => {
                const from = visible.findIndex((view) => view.item.id === String(key))
                if (from >= 0) tunes.move(from, toIndex)
              }
        }
      >
        {visible.map((view, index) => (
          <ListTuneRow
            key={view.item.id}
            view={view}
            position={index + 1}
            instruments={instruments}
            source={sources?.get(view.item.id)}
            moveItems={tunes.moveItems}
            onEdit={rowActions.onEdit}
            onRemove={rowActions.onRemove}
            onSelect={rowActions.onSelect}
            onViewScans={
              tunes.tunesWithScans.has(view.tune.id) ? rowActions.onViewScans : undefined
            }
            selecting={selecting}
            opening={!wide && view.item.id === opening}
          />
        ))}
        {/* In the list under its rows, so the list makes room as it enters. */}
        {orderTip.present &&
          tipRowListNote({
            name: 'list_order',
            tip: orderTip,
            returnFocusRowKey: visible[0]?.item.id,
          })}
      </RowList>
      {scans.viewer}
    </>
  )
}
