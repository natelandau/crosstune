import { Download, FolderMinus, Link, Share, Trash2 } from 'lucide-react'
import type { RowAction } from '../../ui/Row'
import { rowActions } from '../../ui/sharedActions'
import type { MediaRowActions } from './MediaRow'
import { SHARE } from '../recordings/export/exportCopy'
import { ADD_TO_RECORDINGS } from '../links/findRecordingsCopy'
import { PLAY_FIRST, PLAY_FIRST_IN_LISTS, pinRowAction } from './playSourceText'
import { COPY_LINK, REMOVE } from './tuneMediaCopy'

/**
 * A recording or link row of a tune's page, as its actions see it. An action left out does not
 * apply to the row.
 */
export interface TuneRow {
  kind: 'recording' | 'link'
  /** The row is what the tune's lists play first. */
  pinned: boolean
  /** Pins the row. Left out where the row cannot be pinned, such as a recording the plan does
   * not play. */
  onPin?: () => void
  /** Saves a link's audio as a recording. Left out where the link's audio cannot be saved or
   * already is. */
  onAddToRecordings?: () => void
  /** Left out where this browser cannot share the row. */
  onShare?: () => void
  onCopyLink?: () => void
  /** Asks first, then removes the row. */
  onRemove: () => void
}

/**
 * The action that pins the row, as a list of one, or none where the row cannot be pinned. The
 * pinned row has none: the musician moves the pin by pinning another row.
 */
function tuneRowPin(
  row: TuneRow,
  id: 'play-first' | 'play-first-in-lists',
  label: typeof PLAY_FIRST | typeof PLAY_FIRST_IN_LISTS,
): RowAction[] {
  if (!row.onPin || row.pinned) return []
  return rowActions([pinRowAction(row.onPin, label)]).map((action) => ({ ...action, id }))
}

function tuneRowRemove(row: TuneRow): RowAction {
  return {
    id: 'remove',
    label: REMOVE,
    // A link is deleted; a recording only leaves the tune.
    icon: row.kind === 'link' ? Trash2 : FolderMinus,
    tone: 'danger',
    onAction: row.onRemove,
  }
}

/**
 * The row's actions by where each shows. Touch swipes left to Remove and More, and right to
 * Play First. A pointer shows Play First and More on hover, and its More ends with Remove,
 * since it has no swipe. More names where a pin plays first, and never offers a recording Add
 * to Recordings or Copy Link. The right-click, Shift+F10, menu key, or touch hold menu is More
 * then Remove.
 */
export function tuneRowActions(row: TuneRow): MediaRowActions {
  const link = row.kind === 'link'
  const pin = tuneRowPin(row, 'play-first', PLAY_FIRST)
  const extras: (RowAction | null)[] = [
    link && row.onAddToRecordings
      ? {
          id: 'add-to-recordings',
          label: ADD_TO_RECORDINGS,
          icon: Download,
          onAction: row.onAddToRecordings,
        }
      : null,
    row.onShare ? { id: 'share', label: SHARE, icon: Share, onAction: row.onShare } : null,
    link && row.onCopyLink
      ? { id: 'copy-link', label: COPY_LINK, icon: Link, onAction: row.onCopyLink }
      : null,
  ]
  const more = [
    ...tuneRowPin(row, 'play-first-in-lists', PLAY_FIRST_IN_LISTS),
    ...extras.filter((item) => item !== null),
  ]
  const remove = tuneRowRemove(row)
  const menu = [...more, remove]
  return { hover: pin, swipe: [remove], leading: pin, more, hoverMore: menu, menu }
}
