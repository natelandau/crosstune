import { useRef, type Key, type ReactNode } from 'react'
import { DONE } from './confirmCopy'
import { ErrorLine } from './ErrorLine'
import { ButtonRow } from './form/ButtonRow'
import { Group } from './form/Group'
import { RowList } from './RowList'
import { SearchField } from './SearchField'
import { Sheet, SheetPinned } from './Sheet'

/**
 * What pressing Enter in the search did, so the sheet can finish the visit the same way for
 * every kind of row.
 */
export type PickerSubmit = 'picked' | 'created' | 'dismissKeyboard' | 'nothing'

/** How many picks one visit takes. */
export type PickerMode =
  | {
      /** A pick or a new item closes the sheet. */
      mode: 'single'
      /**
       * Above the search: a row under the sheet's title whose button clears the choice and
       * closes.
       */
      clear?: { label: string; onPress: () => void }
    }
  | {
      /** The sheet stays open and the search keeps focus, so several go in one visit. */
      mode: 'multiple'
    }

/** A line of text where a picker's rows would be, such as its empty hint. */
function PickerHint({ children }: { children: string }) {
  return <p className="t-secondary text-secondary px-4 pt-2">{children}</p>
}

/**
 * The shell every picker shares: the sheet with Done, the search field, an error line, the empty
 * and no-match hints, the row list, and what a pick or a new item does to focus or to the
 * sheet. Build a picker on it so only the rows differ. Picks apply at once, so Done alone
 * closes it.
 */
export function PickerSheet({
  title,
  isOpen,
  onOpenChange,
  onClosed,
  selection,
  search,
  list,
  rows,
  hasRows,
  loaded,
  emptyHint,
  noMatchesHint,
  footer,
  error,
}: {
  title: string
  isOpen: boolean
  onOpenChange: (open: boolean) => void
  /** Once the sheet has finished animating away. */
  onClosed?: () => void
  selection: PickerMode
  search: {
    label: string
    query: string
    setQuery: (query: string) => void
    /** Reads the query on Enter and acts; the return value tells the shell how to finish. */
    onSubmit: () => PickerSubmit
  }
  list: {
    label: string
    /** Changes with the content the list shows, so a new content never keeps the old scroll. */
    key: string
    /**
     * A press on a row. The shell then refocuses the search (multiple) or closes the sheet
     * (single).
     */
    onAction: (key: Key) => void
  }
  /** `Row` and `RowListHeading` elements. */
  rows: ReactNode
  hasRows: boolean
  /** The source has been read, so no rows means it is empty rather than still loading. */
  loaded: boolean
  /** Shown in place of the list while the query is blank and the loaded source has no rows. */
  emptyHint?: string
  /** Shown in place of the list while a typed query matches no row. */
  noMatchesHint?: string
  /**
   * Under the list, such as the row that adds the typed title. A new item made there calls
   * `finishCreate`, which closes a single-pick sheet as Enter's new item does.
   */
  footer?: (finishCreate: () => void) => ReactNode
  error?: string | null
}) {
  const searchRef = useRef<HTMLInputElement>(null)
  const multiple = selection.mode === 'multiple'
  const clear = multiple ? undefined : selection.clear
  const idle = !search.query.trim()

  const finishPick = () => {
    if (multiple) searchRef.current?.focus()
    else onOpenChange(false)
  }

  const finishCreate = () => {
    if (!multiple) onOpenChange(false)
  }

  const submit = () => {
    const result = search.onSubmit()
    if (result === 'picked') finishPick()
    else if (result === 'created') finishCreate()
    else if (result === 'dismissKeyboard') searchRef.current?.blur()
  }

  const hint = !loaded || hasRows ? undefined : idle ? emptyHint : noMatchesHint

  return (
    <Sheet
      isOpen={isOpen}
      onOpenChange={onOpenChange}
      onClosed={onClosed}
      title={title}
      // Several picks in one visit want the room of the full height.
      height={multiple ? 'full' : 'part'}
      cancel={null}
      primary={{ label: DONE, onPress: () => onOpenChange(false) }}
    >
      {clear && (
        <Group>
          <ButtonRow
            title={title}
            button={{
              label: clear.label,
              variant: 'destructive',
              onPress: () => {
                clear.onPress()
                onOpenChange(false)
              },
            }}
          />
        </Group>
      )}
      {/* The list scrolls with the sheet, so the search stays pinned above it. */}
      <SheetPinned className="px-4 pt-2 pb-2">
        <SearchField
          ref={searchRef}
          label={search.label}
          value={search.query}
          onChange={search.setQuery}
          onSubmit={submit}
        />
      </SheetPinned>
      <ErrorLine error={error} place="bar" />
      {hint && <PickerHint>{hint}</PickerHint>}
      {hasRows && (
        <RowList
          key={list.key}
          label={list.label}
          virtualized
          onAction={(key) => {
            list.onAction(key)
            finishPick()
          }}
        >
          {rows}
        </RowList>
      )}
      {footer?.(finishCreate)}
    </Sheet>
  )
}
