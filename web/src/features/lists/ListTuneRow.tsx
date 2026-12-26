import { ListChecks, ListX, SquarePen } from 'lucide-react'
import { memo } from 'react'
import type { Instrument } from '../../api/vocabulary'
import { NOT_PLAYABLE, REMOVE } from './listsCopy'
import type { RowSource } from './useListRowSource'
import type { ListItemView } from './useLists'
import { usePlayingTune } from '../player/usePlayingTune'
import { SELECT } from '../selection/selectionCopy'
import { EDIT_TUNE } from '../tune/tuneScreenCopy'
import type { MenuItem } from '../../ui/menuTypes'
import { TuneRowView } from '../catalog/TuneRow'
import type { RowAction } from '../../ui/Row'
import { moveActions } from '../../ui/sharedActions'
import { scansAction } from '../scans/scansAction'
import { ListRowPlay } from './ListRowPlay'
import { formatCount } from '../../text/format'

/**
 * A tune in a list: the tune row's parts, then its own play control. Its position shows
 * nowhere. A screen reader finds it in the row's content, not in the row's name. Scans, for a
 * tune that has any, Edit, and Remove are its actions, and its menu adds the moves before
 * Remove, so Remove stays last. While the player holds a recording or link of the tune, the
 * row takes a light tint.
 *
 * Memoized, and its handlers take the row's view, so a list passes the same handlers to every
 * row and a change elsewhere on the screen re-renders none of them.
 */
export const ListTuneRow = memo(function ListTuneRow({
  view,
  position,
  instruments,
  source,
  moveItems,
  onEdit,
  onRemove,
  onSelect,
  onViewScans,
  selecting = false,
  opening,
}: {
  view: ListItemView
  /** Counted from 1. */
  position: number
  instruments: ReadonlySet<Instrument>
  /** What the row plays: null for nothing, undefined until the list's media has been read. */
  source: RowSource | null | undefined
  /** The moves that apply to the row at `index`, counted from 0. */
  moveItems: (view: ListItemView, index: number) => MenuItem[]
  onEdit: (view: ListItemView) => void
  onRemove: (view: ListItemView) => void
  /** Opens selection with this row selected. */
  onSelect: (view: ListItemView) => void
  /** Opens the tune's scans; present only for a tune that has any. */
  onViewScans?: (view: ListItemView) => void
  /** The list is selecting, so the row has no actions of its own. */
  selecting?: boolean
  opening?: boolean
}) {
  // Any recording or link of the tune, as on the catalog's rows, so the two screens agree.
  const playing = usePlayingTune() === view.tune.id
  const edit: RowAction = {
    id: 'edit',
    label: EDIT_TUNE,
    icon: SquarePen,
    onAction: () => onEdit(view),
  }
  const remove: RowAction = {
    id: 'remove',
    label: REMOVE,
    icon: ListX,
    tone: 'danger',
    onAction: () => onRemove(view),
  }
  const scans = scansAction(onViewScans && (() => onViewScans(view)))
  const menu: RowAction[] = [
    { id: 'select', label: SELECT, icon: ListChecks, onAction: () => onSelect(view) },
    ...scans,
    edit,
    ...moveActions(moveItems(view, position - 1)),
    remove,
  ]
  return (
    <TuneRowView
      id={view.item.id}
      entry={view}
      instruments={instruments}
      actions={selecting ? [] : [...scans, edit, remove]}
      menu={selecting ? [] : menu}
      opening={opening}
      playing={playing}
      notice={source === null ? NOT_PLAYABLE : undefined}
      control={
        <ListRowPlay
          source={source}
          title={view.tune.title}
          listId={view.item.list_id}
          tuneId={view.tune.id}
          playing={playing}
        />
      }
      lead={<span className="sr-only">{formatCount(position)}, </span>}
    />
  )
})
