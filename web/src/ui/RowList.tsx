import { useReducedMotionConfig } from 'motion/react'
import {
  Children,
  Fragment,
  isValidElement,
  useCallback,
  useEffect,
  useMemo,
  useRef,
  useState,
  type ReactNode,
} from 'react'
import {
  DropIndicator,
  GridList,
  GridListItem,
  ListLayout,
  useDragAndDrop,
  type Key,
  type Selection,
  Virtualizer,
} from 'react-aria-components'
import { useStampedDensity } from '../platform/density'
import { isMacControlPress } from '../platform/keyPlatform'
import { useListMotion } from './listMotion'
import { useLatest } from './useLatest'
import type { FrameSource } from './edgeScroll'
import { SELECTION_MARK_SELECTOR } from './markDrag'
import { restoreFocusAfterDialog } from './dialogFocus'
import { refuseNextClick } from './refuseClick'
import { useSubheadingLevel } from './headingLevel'
import {
  beginReorderDrag,
  dropIndex,
  isNoteKey,
  LIST_ITEM_SELECTOR,
  moveRowLabel,
  NOTE_KEY_PREFIX,
  ReorderContext,
  ROW_CONTROL_SELECTOR,
  ROW_NOTE_ATTRIBUTE,
  ROW_SELECTOR,
  rowsOf,
  type Reorder,
  type ReorderDrag,
  type ReorderItem,
} from './reorder'
import { MenuAtPoint } from './Menu'
import {
  RowSelectionContext,
  type RowGesture,
  type RowSelection,
  type SelectionMenu,
} from './rowGestures'
import { SwipeGroup, useSwipeGate } from './RowSwipe'
import { useRowGestures } from './useRowGestures'

// A type of its own, so a row dropped outside the list carries nothing another app would read.
const ROW_DRAG_TYPE = 'application/x-crosstune-row'
// How far a mouse press moves before it becomes a drag, so a click with a shaky hand stays one.
const DRAG_SLOP_PX = 4
// A row's height before any is measured, which sizes the scrollbar of a virtualized list.
const FIRST_ESTIMATE_PX = 48

// The virtualizer stops pointer events on its rows while anything scrolls, and what scrolls is
// always a box around the list: a tap just after a scroll would do nothing.
const VIRTUAL_POINTER = '[&>[role=presentation]]:pointer-events-auto!'

/**
 * Lays rows out again only when the list's width changes. A page-height list is as tall as its
 * rows, so the stock layout, which also starts over on a height change, would drop every
 * measured row each time one is measured, and the list would never settle. A hidden list, at
 * width 0, keeps its layout, so it shows again with its rows where they were.
 */
class RowLayout<T> extends ListLayout<T> {
  override shouldInvalidate(...[next, previous]: Parameters<ListLayout<T>['shouldInvalidate']>) {
    return next.width !== previous.width && next.width > 0
  }
}

/**
 * The height a virtualized list guesses for a row it has not measured: the mean of the rows it
 * has. A guess off by a few px, over a long list, moves a row a jump such as End lands on out
 * of view once the rows above it are measured.
 */
function useRowEstimate(list: HTMLElement | null, enabled: boolean): number {
  const [estimate, setEstimate] = useState(FIRST_ESTIMATE_PX)
  useEffect(() => {
    if (!list || !enabled) return
    const observer = new ResizeObserver(() => {
      const rows = rowsOf(list)
      if (rows.length === 0) return
      const mean = Math.round(rows.reduce((sum, row) => sum + row.offsetHeight, 0) / rows.length)
      if (mean > 0) setEstimate((current) => (Math.abs(current - mean) >= 1 ? mean : current))
    })
    observer.observe(list)
    return () => observer.disconnect()
  }, [list, enabled])
  return estimate
}

/** The outlined box rows sit in, a hairline between each. */
export const ROW_BOX = 'group-rows border-default rounded-(--radius) border'
// Clips the rows to its corners, so a row's tint or swipe actions never cross the outline.
const BOX = `${ROW_BOX} overflow-hidden`

/**
 * Put content between a `RowList`'s rows that is not a row, such as a tip about the row above
 * it. The arrow keys reach it, so its controls do too, but it never selects, opens, or drags.
 * @param name Unique among the list's notes.
 * @param label What a screen reader names the item by.
 */
export function RowListNote({
  name,
  label,
  children,
}: {
  name: string
  label: string
  children: ReactNode
}) {
  return (
    <GridListItem
      id={`${NOTE_KEY_PREFIX}${name}`}
      textValue={label}
      {...{ [ROW_NOTE_ATTRIBUTE]: '' }}
      // Never empty, since a virtualized list draws no item measured at zero height, and a
      // card that grows from zero would never draw.
      className="min-h-px rounded-(--radius)"
    >
      {children}
    </GridListItem>
  )
}

/**
 * Name a group of rows in a `RowList`, such as "Not Linked" above the rows that are. A screen
 * reader announces it as a heading. Like a note it never selects, opens, or drags.
 * @param id Unique among the list's headings.
 */
export function RowListHeading({ id, children }: { id: string; children: string }) {
  const Heading = `h${useSubheadingLevel()}` as const
  return (
    <GridListItem
      id={`${NOTE_KEY_PREFIX}heading:${id}`}
      textValue={children}
      {...{ [ROW_NOTE_ATTRIBUTE]: '' }}
      className="px-3 pt-3 pb-1"
    >
      <Heading className="t-secondary text-secondary">{children}</Heading>
    </GridListItem>
  )
}

/** Whether `children` hold a `RowListNote` or `RowListHeading`, at any depth of fragments. */
function holdsNoteOrHeading(children: ReactNode): boolean {
  return Children.toArray(children).some(
    (child) =>
      isValidElement<{ children?: ReactNode }>(child) &&
      (child.type === RowListNote ||
        child.type === RowListHeading ||
        (child.type === Fragment && holdsNoteOrHeading(child.props.children))),
  )
}

/** The selected rows, as a caller gives them: `Selection` with a set nothing here changes. */
type SelectedKeys = 'all' | ReadonlySet<Key>

/** The keys whose selection differs between two selections, or null when either is all. */
function changed(before: SelectedKeys, after: SelectedKeys): Key[] | null {
  if (before === 'all' || after === 'all') return null
  return [...before, ...after].filter((key) => before.has(key) !== after.has(key))
}

/** Reports what a click or key on a selecting list changed, as one gesture; null is every row. */
function reportToggled(keys: Key[] | null, report: (gesture: RowGesture) => void): void {
  const ids = keys?.map(String)
  if (!ids) report({ kind: 'all' })
  else if (ids.length === 1) report({ kind: 'toggle', id: ids[0]! })
  else if (ids.length > 1) report({ kind: 'toggleEach', ids })
}

/**
 * A list of rows with no separators; selection is a tint on the row, not a divider. At most
 * one of its rows is swiped open at a time, and a swipe or hold never opens or selects a row.
 * A `single` list whose selection follows focus, so the arrows move the selection, takes
 * `selectionBehavior="replace"`. One whose selection follows focus only once a row is open
 * has no selection mode until then and opens a row through `onAction`, with `replace` kept
 * throughout: React Aria adopts a changed behavior a commit late, and a running view transition
 * holds that commit back, so an arrow pressed during one would move focus and select nothing.
 *
 * With `onReorder`, a mouse or pen drag of the whole row runs a live drag on pointer events,
 * a touch long press then a drag runs the same drag through the row's own gesture, and the
 * keyboard drag from each row's move button reorders through React Aria. In a multiple
 * selection list the mouse and keyboard reorder only while nothing is selected: a selection
 * dragged together has no single place to land.
 */
export function RowList({
  label,
  children,
  selectionMode = 'none',
  selectionBehavior,
  disallowEmptySelection,
  selectedKeys,
  onSelectionChange,
  onAction,
  onRowGesture,
  selectionMenu,
  disabledKeys,
  bleed = false,
  boxed = false,
  onReorder,
  moveLabel = (item) => moveRowLabel(item.title),
  frames,
  arriving = false,
  virtualized = false,
}: {
  label: string
  children: ReactNode
  selectionMode?: 'none' | 'single' | 'multiple'
  selectionBehavior?: 'toggle' | 'replace'
  disallowEmptySelection?: boolean
  selectedKeys?: SelectedKeys
  onSelectionChange?: (keys: Selection) => void
  onAction?: (key: Key) => void
  /**
   * Hears what the user does to select several rows, with each id the row's key as a string.
   * Passing it gives every row a selection mark, and reports clicks with Shift or the command
   * key, Shift with an arrow key, and select all. In a `multiple` list it also takes the place of
   * `onSelectionChange`, and hears each row a click or key toggles. It does not support
   * `disabledKeys`: Shift with an arrow key would report a disabled row that the focus passes
   * over.
   */
  onRowGesture?: (gesture: RowGesture) => void
  /**
   * The actions on the whole selection, which a right-click or the menu key on a selected row
   * opens. It needs `onRowGesture`.
   */
  selectionMenu?: SelectionMenu
  /** Rows that show but answer nothing. */
  disabledKeys?: Iterable<Key>
  /**
   * Sets the rows' content on the surrounding text's edge, so only the row highlight reaches
   * into the gutter, as a document page's rows do.
   */
  bleed?: boolean
  /** Draws the rows in an outlined box with a line between rows, in place of the inset. */
  boxed?: boolean
  /**
   * Moves the row to `toIndex`, counted among the rows with it taken out. In a multiple
   * selection list the mouse and the keyboard drag offer it only while no row is selected; a
   * touch drag always moves one row.
   * Leaving it out pauses reordering. Its first arrival mounts the rows again, which drops
   * focus in the list and closes an open swipe, so pass it from the first render when you can.
   */
  onReorder?: (key: Key, toIndex: number) => void
  /** Names a row's keyboard drag button. */
  moveLabel?: (item: ReorderItem) => string
  /** The frames a drag scrolls the list on while it rests at an edge; Motion's by default. */
  frames?: FrameSource
  /** Fades in, since it took the place of an empty state; see `useHadContent`. */
  arriving?: boolean
  /**
   * Renders only the rows in view, for a list as long as the catalog, at full height in whatever
   * scrolls around it, such as a pane or a sheet. Rows of a virtualized list are plain items: no
   * reorder, since a drag measures every row.
   */
  virtualized?: boolean
}) {
  const gate = useSwipeGate()
  const list = useRef<HTMLDivElement>(null)
  const observesItemSize = useMemo(
    () => virtualized && holdsNoteOrHeading(children),
    [virtualized, children],
  )
  const onReorderRef = useLatest(onReorder)
  const moveLabelRef = useLatest(moveLabel)
  const reduceMotion = useReducedMotionConfig() ?? false
  const density = useStampedDensity()
  const densityRef = useLatest(density)
  const holding = useRef(false)
  // State as well as the ref, since the list mounts again once it can first reorder.
  const [listElement, setListElement] = useState<HTMLDivElement | null>(null)
  useListMotion(listElement, reduceMotion, virtualized)
  // Held here rather than by the virtualizer, so the list can read the order of rows not drawn.
  const [layout] = useState(() => new RowLayout<object>())
  const estimate = useRowEstimate(listElement, virtualized)
  const layoutOptions = useMemo(() => ({ estimatedRowHeight: estimate }), [estimate])
  const listRef = useCallback((element: HTMLDivElement | null) => {
    list.current = element
    setListElement(element)
  }, [])
  const canReorder = onReorder !== undefined
  // React Aria's drag hooks cannot come or go under a mounted GridList, so the list mounts
  // again the first time it can reorder, such as once a list that rendered while loading gets
  // its `onReorder`, and keeps the hooks from then on, idle while `onReorder` is absent.
  const [reorderable, setReorderable] = useState(canReorder)
  if (canReorder && !reorderable) setReorderable(true)
  // Held here when the caller does not, so a refused change never reaches the list.
  const [ownSelection, setOwnSelection] = useState<SelectedKeys>(() => new Set())
  const selection = selectedKeys ?? ownSelection
  // A single selection marks the open item, and a drag of it or of any other row moves one row.
  const dragsRows =
    canReorder && (selectionMode === 'single' || (selection !== 'all' && selection.size === 0))
  const dragsRowsRef = useLatest(dragsRows)
  const beginDragRef = useLatest((key: Key, pressY: number): ReorderDrag | null => {
    if (!onReorderRef.current || !list.current) return null
    return beginReorderDrag(
      list.current,
      key,
      pressY,
      (moved, to) => onReorderRef.current?.(moved, to),
      { reduceMotion, frames },
    )
  })

  // Listening on the list from the start, not from the hold: a touch's own listeners cannot
  // be added once its moves are under way, and a passive one could not refuse the scroll.
  useEffect(() => {
    const current = list.current
    if (!canReorder || !current) return
    const onTouchMove = (event: TouchEvent) => {
      if (holding.current) event.preventDefault()
    }
    current.addEventListener('touchmove', onTouchMove, { passive: false })
    return () => current.removeEventListener('touchmove', onTouchMove)
  }, [canReorder])
  // A mouse or pen drag runs the same live drag a touch does, in place of the browser's own drag
  // image and drop line, so the row lifts and the rows around it slide aside.
  useEffect(() => {
    const current = list.current
    if (!canReorder || !current) return
    // Ends the press under way, if any, so no listener outlives the list or a lost release.
    let abort: (() => void) | null = null
    const rowAt = (target: EventTarget | null) =>
      target instanceof Element ? target.closest<HTMLElement>(ROW_SELECTOR) : null
    const onDragStart = (event: DragEvent) => {
      if (!(event.target instanceof Element) || !event.target.closest(LIST_ITEM_SELECTOR)) return
      event.preventDefault()
      // Before React Aria's own drag start on the row, which would begin a native drag.
      event.stopPropagation()
    }
    const onPointerDown = (down: PointerEvent) => {
      if (down.button !== 0 || !down.isPrimary || isMacControlPress(down)) return
      // A touch, and a pen on a touch layout, drag after a long press through the row's swipe.
      if (
        down.pointerType === 'touch' ||
        (down.pointerType === 'pen' && densityRef.current === 'touch')
      )
        return
      abort?.()
      if (!dragsRowsRef.current || !onReorderRef.current) return
      const row = rowAt(down.target)
      if (!row || !current.contains(row)) return
      const held = `${ROW_CONTROL_SELECTOR}, ${SELECTION_MARK_SELECTOR}`
      if ((down.target as Element).closest(held)) return
      const key = row.dataset.key as string
      let drag: ReorderDrag | null = null
      const finish = (drop: boolean) => {
        if (drag) {
          drag.end(drop)
          // The press ended away from where it began, or on a row that moved under it; either
          // way it was a drag, not a click on whatever row is there now.
          refuseNextClick()
        }
        abort = null
        delete document.documentElement.dataset.rowDrag
        window.removeEventListener('pointermove', onMove)
        window.removeEventListener('pointerup', onUp, true)
        window.removeEventListener('pointercancel', onCancel)
        window.removeEventListener('keydown', onKey, true)
        window.removeEventListener('blur', onBlur)
      }
      const onMove = (move: PointerEvent) => {
        if (move.pointerId !== down.pointerId) return
        if (!drag) {
          if (Math.hypot(move.clientX - down.clientX, move.clientY - down.clientY) < DRAG_SLOP_PX)
            return
          drag = beginDragRef.current(key, down.clientY)
          if (!drag) return finish(false)
          // React Aria pressed the row on the way down; a cancel keeps the drop from selecting
          // or opening it.
          row.dispatchEvent(
            new PointerEvent('pointercancel', {
              pointerId: down.pointerId,
              pointerType: down.pointerType,
              bubbles: true,
            }),
          )
          document.documentElement.dataset.rowDrag = ''
        }
        drag.move(move.clientY)
      }
      const onUp = (up: PointerEvent) => {
        if (up.pointerId === down.pointerId) finish(true)
      }
      const onCancel = (cancel: PointerEvent) => {
        if (cancel.pointerId === down.pointerId && cancel.isTrusted) finish(false)
      }
      const onKey = (key: KeyboardEvent) => {
        if (!drag || key.key !== 'Escape') return
        key.preventDefault()
        key.stopPropagation()
        finish(false)
      }
      const onBlur = () => finish(false)
      window.addEventListener('pointermove', onMove)
      window.addEventListener('pointerup', onUp, true)
      window.addEventListener('pointercancel', onCancel)
      window.addEventListener('keydown', onKey, true)
      window.addEventListener('blur', onBlur)
      abort = onBlur
    }
    current.addEventListener('dragstart', onDragStart, true)
    current.addEventListener('pointerdown', onPointerDown)
    return () => {
      current.removeEventListener('dragstart', onDragStart, true)
      current.removeEventListener('pointerdown', onPointerDown)
      abort?.()
    }
  }, [canReorder, dragsRowsRef, onReorderRef, beginDragRef, densityRef])
  const { dragAndDropHooks } = useDragAndDrop(
    useMemo(
      () => ({
        isDisabled: !dragsRows,
        getItems: (keys: Set<Key>) =>
          [...keys]
            .filter((key) => !isNoteKey(key))
            .map((key) => ({ [ROW_DRAG_TYPE]: String(key) })),
        onReorder: ({ keys, target }) => {
          // One row moves at a time; a selection dragged together has no single place to go.
          if (keys.size !== 1 || !list.current || target.dropPosition === 'on') return
          const [key] = [...keys] as [Key]
          if (isNoteKey(key)) return
          // A note is a drop target too, so a drop beside one lands among the rows around it.
          const items = [...list.current.querySelectorAll<HTMLElement>(LIST_ITEM_SELECTOR)].map(
            (item) => item.dataset.key!,
          )
          const from = items.indexOf(String(key))
          const at = items.indexOf(String(target.key))
          if (from < 0 || at < 0) return
          const others = items.filter((_, index) => index !== from)
          const rowsBefore = (keysBefore: string[]) =>
            keysBefore.filter((item) => !isNoteKey(item)).length
          const to = rowsBefore(others.slice(0, dropIndex(from, at, target.dropPosition)))
          if (to !== rowsBefore(items.slice(0, from))) onReorderRef.current?.(key, to)
        },
        renderDropIndicator: (target) => (
          <DropIndicator
            target={target}
            className="data-[drop-target]:bg-accent -my-px h-0.5 rounded-full"
          />
        ),
      }),
      [onReorderRef, dragsRows],
    ),
  )
  const reorder = useMemo<Reorder>(
    () => ({
      moveLabel: (item) => moveLabelRef.current(item),
      hold: (active) => {
        holding.current = active && onReorderRef.current !== undefined
      },
      begin: (key, pressY) => beginDragRef.current(key, pressY),
    }),
    [moveLabelRef, onReorderRef, beginDragRef],
  )
  const onRowGestureRef = useLatest(onRowGesture)
  const reportsGestures = onRowGesture !== undefined
  const selecting = selectionMode === 'multiple'
  const itemKeys = () =>
    virtualized
      ? [...(layout.virtualizer?.collection ?? [])].map((item) => String(item.key))
      : [...(list.current?.querySelectorAll<HTMLElement>(LIST_ITEM_SELECTOR) ?? [])].map(
          (item) => item.dataset.key!,
        )
  const hasRow = (id: string) =>
    virtualized
      ? Boolean(layout.virtualizer?.collection.getItem(id))
      : Boolean(list.current?.querySelector(`${ROW_SELECTOR}[data-key="${CSS.escape(id)}"]`))
  const ignoresChanges = useRowGestures(listElement, {
    onRowGesture,
    selecting,
    itemKeys,
    hasRow,
    frames,
  })
  const [menuAt, setMenuAt] = useState<{ x: number; y: number } | null>(null)
  const hasSelectionMenu =
    selecting && selectionMenu !== undefined && (selection === 'all' || selection.size > 0)
  // Closed for good once nothing is selected, or it would open again with the next selection.
  if (menuAt && !hasSelectionMenu) setMenuAt(null)
  const restoreFocusRef = useLatest(selectionMenu?.restoreFocus)
  // A frame later, once React Aria has had its turn to hand focus to the row, which an action or
  // a sync may have taken away, at times with the whole list. A sheet or question the action opened
  // keeps it until that closes.
  const keepFocus = useCallback(() => {
    requestAnimationFrame(() => {
      restoreFocusAfterDialog(() => {
        // A long list fills the pane, and focus would scroll the rows above it away.
        if (list.current) list.current.focus({ preventScroll: true })
        else restoreFocusRef.current?.()
      })
    })
  }, [restoreFocusRef])
  const openSelectionMenuRef = useLatest<RowSelection['openSelectionMenu']>((id, row, at) => {
    if (!hasSelectionMenu || (selection !== 'all' && !selection.has(id))) return false
    // The press may have put the focus on a control in the row, or nowhere.
    row.focus({ preventScroll: true })
    setMenuAt(at)
    return true
  })
  // Holds nothing that changes with the selection, so a new selection draws no row for it.
  const rowSelection = useMemo<RowSelection | null>(
    () =>
      reportsGestures
        ? {
            selecting,
            onRowGesture: (gesture) => onRowGestureRef.current?.(gesture),
            openSelectionMenu: (...request) => openSelectionMenuRef.current(...request),
          }
        : null,
    [reportsGestures, selecting, onRowGestureRef, openSelectionMenuRef],
  )
  const grid = (
    <GridList
      key={reorderable ? 'reorderable' : 'fixed'}
      ref={listRef}
      aria-label={label}
      // A letter belongs to the app's shortcuts, and `/` searches.
      disallowTypeAhead
      dragAndDropHooks={reorderable ? dragAndDropHooks : undefined}
      selectionMode={selectionMode}
      selectionBehavior={selectionBehavior}
      disallowEmptySelection={disallowEmptySelection}
      selectedKeys={selection as Selection}
      disabledKeys={disabledKeys}
      onSelectionChange={(keys) => {
        if (ignoresChanges.current) return
        const changedKeys = changed(selection, keys)
        if (changedKeys?.some(gate.blocks)) return
        if (changedKeys?.some(isNoteKey)) return
        setOwnSelection(keys)
        if (selecting && onRowGesture) reportToggled(changedKeys, onRowGesture)
        else onSelectionChange?.(keys)
      }}
      onAction={
        onAction &&
        ((key) => {
          if (!ignoresChanges.current && !isNoteKey(key) && !gate.blocks(key)) onAction(key)
        })
      }
      // Positioned and isolated, so a removed row's last frame is placed within the list and
      // fades beneath the rows that slide over it.
      className={`relative isolate ${virtualized ? '' : 'flex flex-col'} ${boxed ? BOX : bleed ? '-mx-3' : virtualized ? '' : 'px-2'} ${arriving ? 'arrive' : ''} ${virtualized ? VIRTUAL_POINTER : ''}`}
    >
      {children}
    </GridList>
  )
  // The virtualizer sizes its rows to the list's full width, padding included, so a virtualized
  // list takes its inset from a wrapper or it would overhang its edge. A list never scrolls its
  // own box: the box moves with its rows, so a row's place in it is the same before and after
  // a scroll.
  const placed = virtualized && !bleed ? <div className="px-2">{grid}</div> : grid
  return (
    <SwipeGroup gate={gate}>
      <RowSelectionContext value={rowSelection}>
        <ReorderContext value={reorderable ? reorder : null}>
          {virtualized ? (
            // A note, such as a tip, changes its height as it enters and leaves, and a heading
            // wraps with the text size, so items are observed while either is in the list.
            <Virtualizer
              layout={layout}
              layoutOptions={layoutOptions}
              shouldObserveItemSize={observesItemSize}
            >
              {placed}
            </Virtualizer>
          ) : (
            grid
          )}
        </ReorderContext>
      </RowSelectionContext>
      {/* The list's, not a row's, so it outlasts the row it opened from. */}
      {selectionMenu && (
        <MenuAtPoint
          label={selectionMenu.label}
          entries={selectionMenu.items}
          at={menuAt}
          onClose={() => setMenuAt(null)}
          onClosed={keepFocus}
        />
      )}
    </SwipeGroup>
  )
}
