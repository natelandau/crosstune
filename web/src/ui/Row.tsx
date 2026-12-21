import { useReducedMotionConfig } from 'motion/react'
import { ArrowUpDown, Ellipsis, type LucideIcon } from 'lucide-react'
import {
  memo,
  useCallback,
  useContext,
  useEffect,
  useId,
  useLayoutEffect,
  useMemo,
  useRef,
  useState,
  type ReactNode,
  type RefObject,
} from 'react'
import {
  Button as AriaButton,
  GridListItem,
  ListStateContext,
  SelectionIndicatorContext,
  useSlottedContext,
  type Key,
} from 'react-aria-components'
import { ControlDescription } from './ControlDescription'
import { isContextMenuKey } from './contextMenuKey'
import { useStampedDensity } from '../platform/density'
import { useLatest } from './useLatest'
import { DURATION, EASE_CSS } from '../theme/motion'
import { IconButton, type IconButtonProps, type IconButtonVariant } from './IconButton'
import { ActionSheet, Menu, MenuAtPoint } from './Menu'
import { actionEntries } from './sharedActions'
import { MORE } from './menuCopy'
import { ReorderContext } from './reorder'
import { RowSwipe } from './RowSwipe'
import { keepPress } from './keepPress'
import { restoreFocusIfLost } from './paneFocus'
import { RowSelectionContext } from './rowGestures'
import { SelectionMark } from './SelectionMark'

export interface RowAction {
  id: string
  label: string
  /**
   * Shown on a touch swipe action when `label` is too long for it; `label` stays its name. It
   * must be words from `label`, such as Archive for Archive tune, so a spoken command that
   * reads the visible text still matches the name (WCAG 2.5.3).
   */
  shortLabel?: string
  icon: LucideIcon
  tone?: 'neutral' | 'warning' | 'danger'
  /** Why the action cannot be used right now; it stays, disabled, with this reason. */
  disabled?: string
  onAction: () => void
}

// The event React Aria's focus scope sends from the element it is about to restore focus to; a
// list that hears it takes the focus for its row instead.
const FOCUS_RESTORE_EVENT = 'react-aria-focus-scope-restore'

const ACTION_VARIANT = {
  neutral: 'plain',
  warning: 'destructive',
  danger: 'destructive',
} as const satisfies Record<NonNullable<RowAction['tone']>, IconButtonVariant>

/** Keeps a menu's presses, which reach the row through React's portals, from acting on the row. */
function KeepFromRow({ children }: { children: ReactNode }) {
  return (
    <div
      className="contents"
      {...keepPress}
      // Every key, not only a press: a menu's arrow keys would otherwise move the list's focus.
      onKeyDown={(event) => event.stopPropagation()}
    >
      {children}
    </div>
  )
}

/**
 * A row's hover action that reports being taken away while it holds focus. Its cleanup runs before
 * React removes the button, so focus is still on it.
 */
function HoverAction({
  onRemovedWhileFocused,
  ...props
}: IconButtonProps & { onRemovedWhileFocused: () => void }) {
  const button = useRef<HTMLButtonElement>(null)
  useLayoutEffect(() => {
    const element = button.current
    return () => {
      if (element && document.activeElement === element) onRemovedWhileFocused()
    }
  }, [onRemovedWhileFocused])
  return <IconButton {...props} ref={button} />
}

/** Set `name` on the row element while `value` is defined, and remove it after. */
function useRowAttribute(row: HTMLElement | null, name: string, value: string | undefined) {
  useEffect(() => {
    if (!row || value === undefined) return
    row.setAttribute(name, value)
    return () => row.removeAttribute(name)
  }, [row, name, value])
}

/** Reads a row's layout, and returns what then changes it. */
type SlideStep = () => () => void

let waitingSlides: SlideStep[] = []

/**
 * Runs `step` with those of every other row that changes in the same commit, before the next
 * paint. All of them read before any starts an animation, or each row would lay the page out again.
 */
function slideTogether(step: SlideStep): void {
  waitingSlides.push(step)
  if (waitingSlides.length > 1) return
  queueMicrotask(() => {
    const steps = waitingSlides
    waitingSlides = []
    steps.map((read) => read()).forEach((start) => start())
  })
}

/** The boxes at a row's end: what trails the title, then the control that selecting hides. */
interface RowEndBoxes {
  trailing: RefObject<HTMLElement | null>
  control: RefObject<HTMLElement | null>
}

/** How far a part is drawn from its place by a slide under way. */
const drawnOffset = (part: HTMLElement): number =>
  new DOMMatrix(getComputedStyle(part).transform).m41

/**
 * Slides a row's glyph and title sideways from where they were when `selecting` gives the mark
 * its space or takes it back, and what trails the title as its control gives up its space or
 * takes it back. Sideways only, since a virtualized list counts a vertical transform in the row's
 * height. A title is cut short of what trails it, so a long one never covers it on the way. A row
 * that mounts, such as one scrolled into view, stays still, and so does one out of view.
 */
function useSelectionSlide(
  selecting: boolean,
  {
    area,
    mark,
    glyph,
    title,
    end,
  }: {
    area: RefObject<HTMLElement | null>
    mark: RefObject<HTMLElement | null>
    glyph: RefObject<HTMLElement | null>
    title: RefObject<HTMLElement | null>
    end: RowEndBoxes
  },
): void {
  const shown = useRef(selecting)
  const slides = useRef<Animation[]>([])
  const reduceMotion = useReducedMotionConfig()
  useLayoutEffect(() => {
    if (shown.current === selecting) return
    shown.current = selecting
    slideTogether(() => {
      const running = slides.current.filter((slide) => slide.playState === 'running')
      const stop = () => {
        running.forEach((slide) => slide.cancel())
        slides.current = []
      }
      if (reduceMotion || !area.current?.isConnected || !mark.current) return stop
      const box = area.current.getBoundingClientRect()
      if (box.bottom <= 0 || box.top >= window.innerHeight) return stop
      const space = mark.current.offsetWidth + parseFloat(getComputedStyle(area.current).columnGap)
      // A change partway through a slide goes on from where the parts are.
      const startOf = (part: HTMLElement, change: number) =>
        (running.length > 0 ? drawnOffset(part) : 0) + (selecting ? -change : change)
      const control = end.control.current
      const trailing = control && end.trailing.current
      const trailingStart = trailing
        ? startOf(
            trailing,
            control.offsetWidth + parseFloat(getComputedStyle(control.parentElement!).columnGap),
          )
        : 0
      const starts = [glyph.current, title.current]
        .filter((part) => part !== null)
        .map((part) => ({ part, start: startOf(part, space) }))
      const timing = { duration: DURATION.short * 1000, easing: EASE_CSS }
      return () => {
        stop()
        slides.current = starts.map(({ part, start }) =>
          part.animate(
            {
              transform: [`translateX(${start}px)`, 'translateX(0)'],
              // The spare rem on the other sides keeps every letter whole.
              ...(part === title.current && {
                clipPath: [
                  `inset(-1rem ${Math.max(0, start - trailingStart)}px -1rem -1rem)`,
                  'inset(-1rem 0px -1rem -1rem)',
                ],
              }),
            },
            timing,
          ),
        )
        if (trailing) {
          slides.current.push(
            trailing.animate(
              { transform: [`translateX(${trailingStart}px)`, 'translateX(0)'] },
              timing,
            ),
          )
        }
        if (control && !selecting) {
          slides.current.push(control.animate({ opacity: [0, 1] }, timing))
        }
      }
    })
  }, [selecting, area, mark, glyph, title, end, reduceMotion])
  // The title's element can outlive this row in a virtualized list, and its slide must not.
  useLayoutEffect(() => () => slides.current.forEach((slide) => slide.cancel()), [])
}

// Under reduced motion even the shortest transition draws the old opacity for a frame, beside a
// layout that has already changed.
const MARK =
  'pointer-events-none inline-flex transition-opacity duration-(--dur-short) ease-(--ease) motion-reduce:transition-none'

/**
 * The start of a row in a list that reports gestures: the selection mark, then `leading`. The
 * mark takes space only while selecting, and fades out where it was. Before selecting, hover with
 * a pointer shows an empty checkbox in place of `leading`, which selects the row. A row with no
 * `leading` has no such checkbox.
 */
function RowStart(props: RowStartProps) {
  // React Aria clears the list's state inside a row and hands down the row's own selection here,
  // in a new object each time any row's changes, so only this reads it.
  const isSelected = useSlottedContext(SelectionIndicatorContext)?.isSelected ?? false
  return <RowStartContent {...props} isSelected={isSelected} />
}

interface RowStartProps {
  id: Key
  row: HTMLElement | null
  /** The title's box, which slides along with the glyph. */
  title: RefObject<HTMLElement | null>
  /** What trails the title, which slides into the space of the control that selecting hides. */
  end: RowEndBoxes
  leading: ReactNode
}

const RowStartContent = memo(function RowStartContent({
  id,
  row,
  title,
  end,
  leading,
  isSelected,
}: RowStartProps & { isSelected: boolean }) {
  const touch = useStampedDensity() === 'touch'
  // Read here rather than passed by the row, whose content reaches the page a commit after the
  // list's selection does: the two must end together for the fading mark to keep its check.
  const { selecting, onRowGesture } = useContext(RowSelectionContext) ?? { selecting: false }
  const [drawnSelected, setDrawnSelected] = useState(isSelected)
  if (selecting && drawnSelected !== isSelected) setDrawnSelected(isSelected)
  const area = useRef<HTMLDivElement>(null)
  const mark = useRef<HTMLSpanElement>(null)
  const glyph = useRef<HTMLSpanElement>(null)
  useSelectionSlide(selecting, { area, mark, glyph, title, end })
  const checksOnHover = !selecting && !touch && Boolean(leading)
  // While selecting, the press is the row's own, which toggles it.
  const check = checksOnHover && {
    ...keepPress,
    // The glyph takes focus for its tooltip, and a press would leave it there.
    onMouseDown: (event: React.MouseEvent) => event.preventDefault(),
    onClick: (event: React.MouseEvent) => {
      event.stopPropagation()
      row?.focus()
      onRowGesture?.({ kind: 'check', id: String(id) })
    },
  }
  return (
    <div
      ref={area}
      {...check}
      data-selection-mark={selecting || checksOnHover ? '' : undefined}
      // Fills the row from its start edge to the title, over the row's own padding. With nothing
      // in it, it leaves the layout, so the row keeps no gap for it.
      className={`flex items-center gap-3 px-3 ${
        selecting || leading
          ? `relative -mx-3 shrink-0 self-stretch ${touch ? '-my-1.5' : ''}`
          : 'pointer-events-none absolute inset-y-0 start-0'
        // A finger on the marks selects along them, so the page must not scroll from there. Over the
        // title, which covers the marks while it slides aside.
      } ${selecting && touch ? 'z-1 min-w-(--target) touch-none' : ''}`}
    >
      <span ref={mark} className={`${MARK} ${selecting ? '' : 'absolute start-3 opacity-0'}`}>
        <SelectionMark isSelected={drawnSelected} />
      </span>
      {!touch && leading && (
        // A mark of its own, so it is empty on the open row and while the other one fades. Under
        // the glyph, which stays the hover target for its tooltip.
        <span
          className={`${MARK} absolute start-3 opacity-0 ${checksOnHover ? 'group-hover:opacity-100' : ''}`}
        >
          <SelectionMark isSelected={false} />
        </span>
      )}
      {leading && (
        <span
          ref={glyph}
          className={`relative inline-flex items-center gap-3 transition-opacity duration-(--dur-short) ease-(--ease) motion-reduce:transition-none ${checksOnHover ? 'group-hover:opacity-0' : ''}`}
        >
          {leading}
        </span>
      )}
    </div>
  )
})

/**
 * The end of a row whose last part is a control, such as Play. While the list selects, the row's
 * own press acts on all of it, so the control is hidden and what trails the title takes its space.
 */
function RowEnd({
  row,
  trailingBox,
  controlBox,
  trailing,
  control,
}: {
  row: HTMLElement | null
  trailingBox: RefObject<HTMLSpanElement | null>
  controlBox: RefObject<HTMLSpanElement | null>
  trailing: ReactNode
  control: ReactNode
}) {
  // Read here rather than passed by the row, so it changes in the same commit as the mark.
  const selecting = useContext(RowSelectionContext)?.selecting ?? false
  useLayoutEffect(() => {
    if (selecting && controlBox.current?.contains(document.activeElement)) {
      row?.focus({ preventScroll: true })
    }
  }, [selecting, row, controlBox])
  return (
    <span className="relative inline-flex shrink-0 items-center gap-3">
      {trailing && (
        <span ref={trailingBox} className="inline-flex shrink-0 items-center">
          {trailing}
        </span>
      )}
      {/* Out of the layout but still there to measure, for the slide into and out of its space. */}
      <span
        ref={controlBox}
        className={`inline-flex ${selecting ? 'invisible absolute end-0' : ''}`}
      >
        {control}
      </span>
    </span>
  )
}

/**
 * A list row. Pointer actions lie over the trailing edge, transparent until hover or focus
 * within; opacity, unlike visibility, keeps them in the tab order and the accessibility tree. On touch they sit
 * behind the content and a left swipe reveals them; `leadingActions` sit behind its leading
 * edge, and a right swipe reveals them. `more` adds a More action that opens those items as a
 * menu. Right-click, Shift+F10, the ContextMenu key, or a touch long press opens
 * `menu ?? actions` at the pointer or the row. On a selected row of a list with a menu for its
 * selection, all but the long press open that menu instead.
 */
export function Row({
  id,
  textValue,
  description,
  leading,
  title,
  detail,
  belowTitle,
  trailing,
  trailingControl,
  actions = [],
  leadingActions = [],
  more = [],
  menu,
  dimmed = false,
  playing = false,
  fresh = false,
  stacked = false,
  accentTitle = false,
  titleEnd,
  titleTransition,
  fullTrailing = false,
  current = false,
  chosen = false,
  revealHint = false,
}: {
  id: Key
  textValue: string
  /** Read after the row's name, and never shown. */
  description?: string
  /**
   * Sits before the title, such as a status glyph. In a list that reports gestures, all of it
   * gives way to the checkbox while a pointer is over the row, so leave it out when there is
   * nothing to show.
   */
  leading?: ReactNode
  title: string
  detail?: ReactNode
  /** A line under the title, from the title's start edge, that slides along with it. */
  belowTitle?: ReactNode
  trailing?: ReactNode
  /** A control after `trailing`, such as Play, hidden while the list selects several rows. */
  trailingControl?: ReactNode
  actions?: RowAction[]
  /** Touch only: revealed by a right swipe. */
  leadingActions?: RowAction[]
  /** A More action's menu: on touch beside `actions` in the swipe, on pointer after them. */
  more?: RowAction[]
  menu?: RowAction[]
  dimmed?: boolean
  /** The row of the item the player has loaded, under a light tint. */
  playing?: boolean
  /** A row just added, such as a new recording, which slides in under a brief highlight. */
  fresh?: boolean
  /** Two lines or more on every density, as a recording row is: the title, then `detail`. */
  stacked?: boolean
  /** Draws the title in the accent color, as the playing row of a tune's page does. */
  accentTitle?: boolean
  /** Sits right after the title, such as a pin mark. */
  titleEnd?: ReactNode
  /** The view-transition name the title carries, so a page title can grow out of it. */
  titleTransition?: string
  /** Lets the trailing slot take the width its content needs, instead of at most half the row. */
  fullTrailing?: boolean
  /**
   * Drawn and announced as the open page while the list holds no selection for it, such as a
   * settings category with one of its own pages open.
   */
  current?: boolean
  /**
   * Announced as selected in a list with no selection of its own, such as the current choice of
   * a picker. Draws nothing, so the caller shows its own mark.
   */
  chosen?: boolean
  /** On touch, slides the row partway open once to show that a swipe reveals its actions. */
  revealHint?: boolean
}) {
  const density = useStampedDensity()
  const reorder = useContext(ReorderContext)
  const selection = useContext(RowSelectionContext)
  const titleBox = useRef<HTMLDivElement>(null)
  const trailingBox = useRef<HTMLSpanElement>(null)
  const controlBox = useRef<HTMLSpanElement>(null)
  const endBoxes = useMemo<RowEndBoxes>(() => ({ trailing: trailingBox, control: controlBox }), [])
  const [anchor, setAnchor] = useState<{ x: number; y: number } | null>(null)
  // Touch only: the pointer's More is a menu button of its own.
  const [moreOpen, setMoreOpen] = useState(false)
  const items = menu ?? actions
  // State, not a ref: the collection mounts the real row element after this component's first effect.
  const [row, setRow] = useState<HTMLDivElement | null>(null)
  const openRowMenu = (x: number, y: number) => {
    // A touch hold leaves focus where it was, so the sheet would hand it back to the page on
    // close; focusing the row first makes the row what it returns to.
    if (density === 'touch') row?.focus()
    setAnchor({ x, y })
  }
  /** Opens the selection's menu from a selected row, else the row's own. False when neither is. */
  const openMenu = (x: number, y: number): boolean => {
    if (row && selection?.openSelectionMenu(id, row, { x, y })) return true
    if (items.length === 0) return false
    openRowMenu(x, y)
    return true
  }
  const openMenuRef = useLatest(openMenu)

  // A hover action can take itself away when pressed, such as Play First on the row it pins.
  // The browser then drops focus to the page, so it moves to the next button or the row.
  const hoverActions = useRef<HTMLDivElement>(null)
  const rowRef = useLatest(row)
  const keepFocusInRow = useCallback(
    () =>
      queueMicrotask(() =>
        restoreFocusIfLost(() =>
          (hoverActions.current?.querySelector('button') ?? rowRef.current)?.focus(),
        ),
      ),
    [rowRef],
  )

  // GridListItem does not forward key handlers to its row element.
  useEffect(() => {
    if (!row) return
    const onKeyDown = (event: KeyboardEvent) => {
      if (event.target !== row) return
      if (!isContextMenuKey(event)) return
      const rect = row.getBoundingClientRect()
      // With no menu to show, the keys keep their browser meaning.
      if (openMenuRef.current(rect.left + 16, rect.bottom)) event.preventDefault()
    }
    // React Aria hands focus an overlay restores inside a list to the row, but a control in the
    // row that opened the overlay is where the musician left off.
    const onRestore = (event: Event) => {
      if (event.target !== row) event.stopPropagation()
    }
    row.addEventListener('keydown', onKeyDown)
    row.addEventListener(FOCUS_RESTORE_EVENT, onRestore)
    return () => {
      row.removeEventListener('keydown', onKeyDown)
      row.removeEventListener(FOCUS_RESTORE_EVENT, onRestore)
    }
  }, [row, openMenuRef])
  // GridListItem does not forward these to its row element either. A list with a selection mode
  // sets aria-selected itself, so `chosen` would fight it.
  const descriptionId = useId()
  const listSelects =
    (useContext(ListStateContext)?.selectionManager.selectionMode ?? 'none') !== 'none'
  useRowAttribute(row, 'aria-current', current ? 'page' : undefined)
  useRowAttribute(row, 'aria-selected', chosen && !listSelects ? 'true' : undefined)
  useRowAttribute(row, 'aria-describedby', description ? descriptionId : undefined)
  const touch = density === 'touch'
  const swipeActions: RowAction[] =
    more.length > 0
      ? [{ id: 'more', label: MORE, icon: Ellipsis, onAction: () => setMoreOpen(true) }, ...actions]
      : actions
  const end = trailingControl ? (
    <RowEnd
      row={row}
      trailingBox={trailingBox}
      controlBox={controlBox}
      trailing={trailing}
      control={trailingControl}
    />
  ) : (
    trailing
  )
  const titleText = (
    <span
      data-row-title
      className={`t-body min-w-0 break-words break-keep ${accentTitle ? 'text-accent' : ''}`}
      style={titleTransition ? { viewTransitionName: titleTransition } : undefined}
    >
      {title}
    </span>
  )
  const belowTitleLine = belowTitle && <div className="flex min-w-0 pt-1">{belowTitle}</div>
  // On pointer the detail sits beside the title only when both fit on one line. Otherwise it
  // wraps to a line of its own, which its zero height keeps out of the box, so the clip hides it
  // and it never shows as a fragment. The title wraps to as many lines as it needs. The margin
  // centers a one-line title in the row's target height and spaces a longer one from the row's
  // edges.
  const pointerMargin = 'my-[max(0px,calc((var(--target)-1lh)/2))]'
  // On pointer a line under the title needs a box around both, which takes the margin and slides.
  const pointerBelowTitle = Boolean(belowTitle) && !touch
  const titleLine = (
    <div
      ref={pointerBelowTitle ? undefined : titleBox}
      data-row-line
      className={
        touch
          ? 'flex min-w-0 flex-1 flex-col'
          : `t-body flex min-w-0 flex-wrap items-baseline gap-x-3 overflow-hidden ${pointerBelowTitle ? '' : `flex-1 ${pointerMargin}`}`
      }
    >
      {titleText}
      {touch && belowTitleLine}
      {detail && (
        <span
          data-row-detail
          className={`t-secondary text-secondary min-w-0 ${touch ? 'break-words break-keep' : 'h-0 whitespace-nowrap'}`}
        >
          {detail}
        </span>
      )}
    </div>
  )
  const content = (
    <>
      {selection ? (
        // Keyed, since a virtualized list hands one row's element to another as it scrolls, and
        // no fade or slide may carry over.
        <RowStart key={id} id={id} row={row} title={titleBox} end={endBoxes} leading={leading} />
      ) : (
        leading
      )}
      {stacked ? (
        <div ref={titleBox} className="flex min-w-0 flex-1 flex-col py-1.5">
          <span className="flex min-w-0 items-center gap-1.5">
            {titleText}
            {titleEnd}
          </span>
          {belowTitleLine}
          {detail && <div className="t-secondary text-secondary min-w-0">{detail}</div>}
        </div>
      ) : pointerBelowTitle ? (
        <div ref={titleBox} className={`t-body flex min-w-0 flex-1 flex-col ${pointerMargin}`}>
          {titleLine}
          {belowTitleLine}
        </div>
      ) : (
        titleLine
      )}
      {touch && end}
      {reorder && (
        // The keyboard drag. Opacity, unlike visibility, keeps it in the tab order; React Aria
        // makes it ignore the pointer, so the whole row stays the mouse's drag handle.
        <AriaButton
          slot="drag"
          aria-label={reorder.moveLabel({ id, title })}
          className="bg-page absolute inset-y-0 end-1 my-auto grid size-9 place-items-center rounded-full opacity-0 data-[focus-visible]:opacity-100"
        >
          <ArrowUpDown className="size-5" aria-hidden />
        </AriaButton>
      )}
    </>
  )
  return (
    <GridListItem
      id={id}
      textValue={textValue}
      onContextMenu={(event: React.MouseEvent) => {
        event.preventDefault()
        // A touch hold opens the menu on release from RowSwipe; the browser's own event would
        // open it mid-hold, before the hold can turn into a drag.
        const { pointerType } = event.nativeEvent as PointerEvent
        if (pointerType === 'touch' || (pointerType === 'pen' && touch)) return
        openMenu(event.clientX, event.clientY)
      }}
      ref={setRow}
      data-playing={playing || undefined}
      data-current={current || undefined}
      data-new={fresh || undefined}
      data-dimmed={dimmed || undefined}
      // Clipped sideways where a title slides, so the slide never scrolls the pane.
      className={`group relative flex min-h-(--target) cursor-default items-center rounded-(--radius) transition-[box-shadow,background-color] duration-(--dur-short) ease-(--ease) data-[lifted]:shadow-(--shadow-float) data-[reordering]:z-10 ${
        touch
          ? 'overflow-hidden'
          : `${selection ? 'overflow-x-clip' : ''} data-[selected]:bg-tint data-[current]:bg-tint data-[pressed]:bg-tint! data-[reordering]:bg-page! gap-3 px-3 py-0 data-[current]:[--row-tint:var(--tint)] data-[pressed]:[--row-tint:var(--tint)] data-[reordering]:bg-[linear-gradient(var(--row-tint),var(--row-tint))] data-[selected]:[--row-tint:var(--tint)] ${playing ? 'bg-(--tint-subtle) [--row-tint:var(--tint-subtle)]' : 'not-data-[selected]:not-data-[current]:hover:bg-tint-subtle [--row-tint:transparent] not-data-[selected]:not-data-[current]:hover:[--row-tint:var(--tint-subtle)]'}`
      } ${selection?.selecting ? 'select-none' : ''} ${dimmed ? 'text-primary [--text-primary:var(--text-secondary)]' : ''}`}
    >
      {touch ? (
        // Keyed, since a virtualized list hands one row's element to another as it scrolls, and
        // a swipe's offset must not carry over.
        <RowSwipe
          key={id}
          rowKey={id}
          actions={swipeActions}
          leadingActions={leadingActions}
          onLongPress={items.length > 0 ? openRowMenu : undefined}
          revealHint={revealHint}
        >
          {content}
        </RowSwipe>
      ) : (
        <>
          {content}
          {/* The actions lie over the title's end, never over the trailing slot, which holds
              data such as the key. Resting, they take no width, so the title keeps it all. Their
              faded pad takes no clicks, so a click beside the buttons still reaches the row. */}
          {(end || actions.length > 0 || more.length > 0) && (
            <div
              className={`relative flex shrink-0 items-center self-stretch ${fullTrailing ? '' : 'max-w-1/2'}`}
            >
              {(actions.length > 0 || more.length > 0) && (
                <div
                  ref={hoverActions}
                  className="pointer-events-none absolute inset-y-0 end-full flex items-center gap-1 bg-[linear-gradient(to_right,transparent,var(--row-tint)_1.5rem),linear-gradient(to_right,transparent,var(--page-background)_1.5rem)] ps-8 pe-2 opacity-0 transition-opacity duration-(--dur-short) ease-(--ease) *:pointer-events-auto group-hover:opacity-100 focus-within:opacity-100"
                >
                  {actions.map(
                    ({ id: actionId, label, icon, tone = 'neutral', disabled, onAction }) => (
                      <HoverAction
                        key={actionId}
                        onRemovedWhileFocused={keepFocusInRow}
                        variant={ACTION_VARIANT[tone]}
                        icon={icon}
                        label={label}
                        description={disabled}
                        // aria-disabled rather than disabled, so the tooltip with the reason
                        // still shows on hover.
                        aria-disabled={disabled !== undefined || undefined}
                        onPress={disabled === undefined ? onAction : undefined}
                      />
                    ),
                  )}
                  {more.length > 0 && (
                    <KeepFromRow>
                      <Menu
                        label={title}
                        trigger={<IconButton variant="plain" icon={Ellipsis} label={MORE} />}
                        items={actionEntries(more)}
                      />
                    </KeepFromRow>
                  )}
                </div>
              )}
              {end}
            </div>
          )}
        </>
      )}
      <ControlDescription id={descriptionId} text={description} />
      {items.length > 0 && (
        <KeepFromRow>
          <MenuAtPoint
            label={title}
            entries={actionEntries(items)}
            at={anchor}
            onClose={() => setAnchor(null)}
          />
        </KeepFromRow>
      )}
      {touch && more.length > 0 && (
        <KeepFromRow>
          <ActionSheet
            isOpen={moreOpen}
            onClose={() => setMoreOpen(false)}
            label={title}
            items={actionEntries(more)}
          />
        </KeepFromRow>
      )}
    </GridListItem>
  )
}
