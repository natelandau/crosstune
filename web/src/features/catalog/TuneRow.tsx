import { Archive, ArchiveRestore, ListChecks, SquarePen, Trash2 } from 'lucide-react'
import { memo, type ReactNode } from 'react'
import type { Key } from 'react-aria-components'
import type { Instrument } from '../../api/vocabulary'
import { STATUS_LABELS } from '../../constants'
import { effectiveStatus } from './filters'
import { SELECT } from '../selection/selectionCopy'
import { playedTunings } from '../../domain/instruments'
import { ARCHIVE, ARCHIVED, UNARCHIVE } from '../tune/archiveLabels'
import { keyModeLabel } from '../tune/keyMode'
import { EDIT_TUNE } from '../tune/tuneScreenCopy'
import { DELETE } from '../../ui/confirmCopy'
import { tuneTitleTransition } from '../tune/TuneHeader'
import { Badge } from '../../ui/Badge'
import { KeyPill } from '../../ui/KeyPill'
import { Row, type RowAction } from '../../ui/Row'
import { useTextSize } from '../../theme/appearance'
import { useNarrowScreen } from '../../platform/frame'
import { scansAction } from '../scans/scansAction'
import { spokenRow } from './spokenRow'
import { StatusGlyph } from '../../ui/StatusGlyph'
import type { CatalogEntry } from '../../db/types'

// Parts that sit apart only visually run together for a screen reader, so a hidden comma
// marks each boundary.
const Pause = () => <span className="sr-only">, </span>

const TrailingParts = ({ children }: { children: ReactNode }) => (
  <span className="inline-flex shrink-0 items-center gap-3">{children}</span>
)

/**
 * The one tune row: status glyph, title, the played instruments' tunings and "Archived" in
 * secondary, and the compact key pill trailing, so the keys form a column. The tunings line
 * leaves a standard tuning unsaid, so on touch the second line shows only what is unusual.
 *
 * Memoized, and its handlers take the row's entry, so a list passes the same handlers to every
 * row and a change elsewhere on the screen re-renders none of them.
 */
export const TuneRow = memo(function TuneRow({
  entry,
  instruments,
  onEdit,
  onArchive,
  onDelete,
  onSelect,
  onViewScans,
  selecting = false,
  opening = false,
  playing = false,
  revealHint = false,
}: {
  entry: CatalogEntry
  instruments: ReadonlySet<Instrument>
  /** Opens the tune's scans; present only for a tune that has any. */
  onViewScans?: (entry: CatalogEntry) => void
  onEdit: (entry: CatalogEntry) => void
  onArchive: (entry: CatalogEntry, archived: boolean) => void
  onDelete: (entry: CatalogEntry) => void
  /** Opens selection with this row selected. */
  onSelect: (entry: CatalogEntry) => void
  /** The screen is selecting, so the row has no actions of its own. */
  selecting?: boolean
  /** True for the row whose page is opening, so its title morphs into the page title. */
  opening?: boolean
  /** Marks the row of the tune the player has loaded. */
  playing?: boolean
  /** On touch, slides the row partway open once to show that a swipe reveals its actions. */
  revealHint?: boolean
}) {
  const archived = entry.userTune.archived_at !== null
  const actions: RowAction[] = selecting
    ? []
    : [
        ...scansAction(onViewScans && (() => onViewScans(entry))),
        { id: 'edit', label: EDIT_TUNE, icon: SquarePen, onAction: () => onEdit(entry) },
        {
          id: 'archive',
          label: archived ? UNARCHIVE : ARCHIVE,
          icon: archived ? ArchiveRestore : Archive,
          tone: 'warning',
          onAction: () => onArchive(entry, !archived),
        },
      ]
  // A row shows at most three actions, so Delete, the one a stray swipe should not reach,
  // waits in the menu.
  const menu: RowAction[] = selecting
    ? []
    : [
        { id: 'select', label: SELECT, icon: ListChecks, onAction: () => onSelect(entry) },
        ...actions,
        {
          id: 'delete',
          label: DELETE,
          icon: Trash2,
          tone: 'danger',
          onAction: () => onDelete(entry),
        },
      ]
  return (
    <TuneRowView
      id={entry.tune.id}
      entry={entry}
      instruments={instruments}
      actions={actions}
      menu={menu}
      opening={opening}
      playing={playing}
      revealHint={revealHint}
    />
  )
})

/**
 * The tune row's parts around the caller's own row key and actions, for a tune shown outside
 * the catalog, such as a list's row, which speaks its position.
 */
export function TuneRowView({
  id,
  entry,
  instruments,
  actions,
  menu,
  lead,
  notice,
  name,
  end,
  control,
  showsStatus = true,
  chosen = false,
  playing = false,
  opening = false,
  revealHint = false,
}: {
  id: Key
  entry: CatalogEntry
  instruments: ReadonlySet<Instrument>
  actions?: RowAction[]
  /** The row menu, when it offers more than `actions`. */
  menu?: RowAction[]
  /** Sits before the status glyph, such as a list position. */
  lead?: ReactNode
  /** A last part of the secondary line, such as why the tune cannot play. */
  notice?: string
  /** The row's accessible name, when a press on it does something the default name hides. */
  name?: string
  /** Trails the key, such as the mark of a picker's choice. */
  end?: ReactNode
  /** A control at the row's end, such as Play, which is hidden while the list selects. */
  control?: ReactNode
  /** False drops the status glyph, for a row whose press does not depend on it. */
  showsStatus?: boolean
  /** Announces the row as the current choice of a picker; `end` draws its mark. */
  chosen?: boolean
  /** Marks the row of the item the player has loaded. */
  playing?: boolean
  /** True for the row whose page is opening, so its title morphs into the page title. */
  opening?: boolean
  /** On touch, slides the row partway open once to show that a swipe reveals its actions. */
  revealHint?: boolean
}) {
  const { tune, userTune } = entry
  const archived = userTune.archived_at !== null
  const tunings = playedTunings(tune.tunings, instruments)
  const shownDetail = [tunings, notice ?? ''].filter(Boolean)
  // The chip shows "Archived" apart from the detail line, so only the spoken name carries it here.
  const spokenDetail = [tunings, archived ? ARCHIVED : '', notice ?? ''].filter(Boolean)
  const key = tune.key ? { value: tune.key, ...keyModeLabel(tune.key, tune.modes[0]) } : null
  // At the largest text size, or on the narrowest screens, the chip and key of every archived row
  // move under the title, so a long title keeps its words whole and the rows of a list stay alike.
  const largeText = useTextSize() === 'large'
  const narrowScreen = useNarrowScreen()
  const belowTitle = archived && (largeText || narrowScreen)
  const chipAndKey = (
    <>
      {archived && (
        <span aria-hidden className="inline-flex">
          <Badge>{ARCHIVED}</Badge>
        </span>
      )}
      {key && (
        <span className="inline-flex shrink-0 items-center">
          <span className="sr-only">, Key {key.spoken}</span>
          <span aria-hidden className="inline-flex">
            <KeyPill value={key.value} suffix={key.suffix} compact quiet={archived} />
          </span>
        </span>
      )}
    </>
  )
  return (
    <Row
      id={id}
      textValue={
        name ??
        spokenRow(
          tune.title,
          key?.spoken ?? null,
          STATUS_LABELS[effectiveStatus(userTune)],
          spokenDetail,
        )
      }
      leading={
        (lead || showsStatus) && (
          <>
            {lead}
            {showsStatus && (
              <>
                <StatusGlyph status={userTune.status} archived={archived} />
                <Pause />
              </>
            )}
          </>
        )
      }
      title={tune.title}
      titleTransition={opening ? tuneTitleTransition(tune.id) : undefined}
      detail={
        shownDetail.length > 0 && (
          <>
            <Pause />
            {shownDetail.map((part, index) => (
              <span key={part}>
                {index > 0 && (
                  <>
                    <span aria-hidden> · </span>
                    <Pause />
                  </>
                )}
                {part}
              </span>
            ))}
          </>
        )
      }
      belowTitle={belowTitle && <TrailingParts>{chipAndKey}</TrailingParts>}
      trailing={
        belowTitle
          ? end
          : (archived || key || end) && (
              <TrailingParts>
                {chipAndKey}
                {end}
              </TrailingParts>
            )
      }
      trailingControl={control}
      actions={actions}
      menu={menu}
      dimmed={archived}
      fullTrailing={archived}
      playing={playing}
      chosen={chosen}
      revealHint={revealHint}
    />
  )
}
