import {
  animate,
  motion,
  useDragControls,
  useMotionValue,
  useReducedMotionConfig,
  useTransform,
  type PanInfo,
} from 'motion/react'
import {
  createContext,
  useCallback,
  useContext,
  useEffect,
  useId,
  useLayoutEffect,
  useMemo,
  useRef,
  useState,
  type ComponentProps,
  type PointerEvent as ReactPointerEvent,
  type ReactNode,
} from 'react'
// React Aria exports the modality getter only from this path.
import { getInteractionModality } from 'react-aria/private/interactions/useFocusVisible'
import { Button as AriaButton, type Key } from 'react-aria-components'
import { restoreFocusIfLost } from './paneFocus'
import { ControlDescription, descriptionProps } from './ControlDescription'
import { useLatest } from './useLatest'
import { LONG_PRESS_SURFACE, useLongPress, type LongPress } from './useLongPress'
import { FIRST_RUN_MOTION, SPRING } from '../theme/motion'
import { SELECTION_MARK_SELECTOR } from './markDrag'
import { LIST_ITEM_SELECTOR, ReorderContext, type ReorderDrag } from './reorder'
import type { RowAction } from './Row'

/** The width of each swipe action; every action takes the same. */
export const SWIPE_ACTION_WIDTH = 80

// px/s; a flick this fast settles the row by its direction, wherever the finger lifts.
const FLING_VELOCITY = 500

const FILL: Record<NonNullable<RowAction['tone']>, string> = {
  neutral: 'bg-field text-primary',
  warning: 'bg-warning-fill text-on-warning-fill',
  danger: 'bg-danger text-on-status',
}

/**
 * A swipe action that reports being taken away while it holds focus, such as Play First on the
 * row it pins. Its cleanup runs before React removes the button, so focus is still on it.
 */
function SwipeAction({
  onRemovedWhileFocused,
  ...props
}: ComponentProps<typeof AriaButton> & { onRemovedWhileFocused: () => void }) {
  const button = useRef<HTMLButtonElement>(null)
  useLayoutEffect(() => {
    const element = button.current
    return () => {
      if (element && document.activeElement === element) onRemovedWhileFocused()
    }
  }, [onRemovedWhileFocused])
  return <AriaButton {...props} ref={button} />
}

/**
 * Marks the rows whose last touch gesture was a swipe, a hold, or a tap that closed the row, so
 * the list can refuse the press React Aria still reports for it. A mark ends with the next press
 * on its row outside its actions or any key, the frame after it refuses a press, or its row
 * leaving the page, so only the gesture's own report is refused. A press elsewhere leaves it,
 * since React Aria reports a touch's press a beat after the lift, and the next touch can land
 * first.
 */
export interface SwipeGate {
  mark: (key: Key, row: Element) => void
  unmark: (key: Key) => void
  blocks: (key: Key) => boolean
}

// eslint-disable-next-line react-refresh/only-export-components
export function useSwipeGate(): SwipeGate {
  const [marked] = useState(() => new Map<Key, Element>())
  const frame = useRef(0)
  useEffect(() => {
    const onPointerDown = (event: PointerEvent) => {
      const target = event.target as Element
      // A press on one of the row's own actions is the action's, and the row's report of the
      // gesture before it can still arrive after it.
      const onAction = target.closest?.('[data-swipe-actions]') != null
      for (const [key, row] of marked) {
        if (!row.isConnected || (row.contains(target) && !onAction)) marked.delete(key)
      }
    }
    const clear = () => marked.clear()
    window.addEventListener('pointerdown', onPointerDown, true)
    window.addEventListener('keydown', clear, true)
    return () => {
      cancelAnimationFrame(frame.current)
      window.removeEventListener('pointerdown', onPointerDown, true)
      window.removeEventListener('keydown', clear, true)
    }
  }, [marked])
  return useMemo(
    () => ({
      mark: (key, row) => void marked.set(key, row),
      unmark: (key) => void marked.delete(key),
      blocks: (key) => {
        const row = marked.get(key)
        if (!row) return false
        // A row that has left the page will never report its gesture's press.
        if (!row.isConnected) {
          marked.delete(key)
          return false
        }
        // Wait a frame so every callback of the one refused press still sees the mark.
        cancelAnimationFrame(frame.current)
        frame.current = requestAnimationFrame(() => marked.clear())
        return true
      },
    }),
    [marked],
  )
}

interface SwipeGroupValue {
  openKey: Key | null
  setOpenKey: (update: (open: Key | null) => Key | null) => void
  gate?: SwipeGate
}

const SwipeGroupContext = createContext<SwipeGroupValue | null>(null)

/** Keeps at most one row open among the swipe rows inside it, and marks rows on `gate`. */
export function SwipeGroup({ gate, children }: { gate?: SwipeGate; children: ReactNode }) {
  const [openKey, setOpenKey] = useState<Key | null>(null)
  const value = useMemo(() => ({ openKey, setOpenKey, gate }), [openKey, gate])
  return <SwipeGroupContext value={value}>{children}</SwipeGroupContext>
}

/** Which edge of a row its open actions sit on, or null while it is closed. */
type OpenSide = 'leading' | 'trailing' | null

function useOpenState(rowKey: Key): [OpenSide, (side: OpenSide) => void] {
  const group = useContext(SwipeGroupContext)
  const [ownOpen, setOwnOpen] = useState(false)
  // The group holds only which row is open; the row holds which of its edges.
  const [side, setSide] = useState<'leading' | 'trailing'>('trailing')
  const groupSet = group?.setOpenKey
  const setOpen = useCallback(
    (next: OpenSide) => {
      if (next) setSide(next)
      const open = next !== null
      if (!groupSet) setOwnOpen(open)
      else groupSet((current) => (open ? rowKey : current === rowKey ? null : current))
    },
    [groupSet, rowKey],
  )
  const isOpen = group ? group.openKey === rowKey : ownOpen
  return [isOpen ? side : null, setOpen]
}

interface Gesture extends LongPress {
  movedAfterHold: boolean
  /** The reorder drag that movement after the hold began, until the finger lifts. */
  reorder: ReorderDrag | null
  locked: boolean
  closing: boolean
}

/**
 * A touch row's content over its actions. A leftward drag reveals `actions` and a rightward one
 * `leadingActions`; release snaps open past half their width or on a flick, and a full swipe
 * only opens. A press held still
 * for 500ms and released in place calls `onLongPress` at the press point; in a reorderable
 * list, movement after that hold drags the row instead. Keyboard focus on an action opens the
 * row, so the actions stay reachable without the gesture.
 */
export function RowSwipe({
  rowKey,
  actions,
  leadingActions = [],
  onLongPress,
  revealHint = false,
  children,
}: {
  rowKey: Key
  actions: RowAction[]
  /** Revealed by a rightward swipe, at the row's leading edge. */
  leadingActions?: RowAction[]
  /** Absent when the row has no menu, so a hold is an ordinary press with no buzz. */
  onLongPress?: (x: number, y: number) => void
  /**
   * Turning true slides the row partway open once, holds, and slides it back, to show that a
   * swipe reveals actions. Nothing moves under reduced motion. Turning false slides it home.
   */
  revealHint?: boolean
  children: ReactNode
}) {
  const [openSide, setOpen] = useOpenState(rowKey)
  const isOpen = openSide !== null
  const gate = useContext(SwipeGroupContext)?.gate
  const reorder = useContext(ReorderContext)
  const reorderRef = useLatest(reorder)
  const x = useMotionValue(0)
  const dragControls = useDragControls()
  const reduceMotion = useReducedMotionConfig()
  const root = useRef<HTMLDivElement>(null)
  // The content's offset when the drag began, which Motion measures its offsets from.
  const dragOrigin = useRef(0)
  const lockedAxis = useRef<'x' | 'y' | null>(null)
  const onLongPressRef = useLatest(onLongPress)
  const reasonId = useId()
  const width = actions.length * SWIPE_ACTION_WIDTH
  const leadingWidth = leadingActions.length * SWIPE_ACTION_WIDTH
  // The row's rounded clip antialiases the content and the actions under it alike, so a
  // closed row would fringe its corners in the actions' color. Clip the actions to what the
  // content has uncovered; clip-path leaves them focusable.
  const revealedActionsClip = useTransform(
    x,
    (offset) => `inset(0 0 0 ${Math.max(0, width + offset)}px)`,
  )
  const revealedLeadingClip = useTransform(
    x,
    (offset) => `inset(0 ${Math.max(0, leadingWidth - offset)}px 0 0)`,
  )
  const offsetFor = useCallback(
    (side: OpenSide) => (side === 'trailing' ? -width : side === 'leading' ? leadingWidth : 0),
    [width, leadingWidth],
  )

  const settle = useCallback(
    (side: OpenSide) => {
      animate(x, offsetFor(side), reduceMotion ? { duration: 0 } : SPRING)
      setOpen(side)
    },
    [x, offsetFor, reduceMotion, setOpen],
  )

  useEffect(() => {
    animate(x, offsetFor(openSide), reduceMotion ? { duration: 0 } : SPRING)
  }, [openSide, x, offsetFor, reduceMotion])

  useEffect(() => {
    if (!isOpen) return
    const close = () => setOpen(null)
    const onPointerDown = (event: PointerEvent) => {
      if (!root.current?.contains(event.target as Node)) close()
    }
    const onScroll = () => {
      if (!root.current?.contains(document.activeElement)) close()
    }
    document.addEventListener('pointerdown', onPointerDown, true)
    window.addEventListener('scroll', onScroll, true)
    return () => {
      document.removeEventListener('pointerdown', onPointerDown, true)
      window.removeEventListener('scroll', onScroll, true)
    }
  }, [isOpen, setOpen])

  const isOpenRef = useLatest(isOpen)
  const openSideRef = useLatest(openSide)
  const settleRef = useLatest(settle)
  const gesture = useLongPress<Gesture>(
    {
      onHold: () => {
        // React Aria's own long press, which selects a row that also has an action, lands on
        // this tick too; the hold belongs to the menu and the reorder drag.
        if (root.current) gate?.mark(rowKey, root.current)
        reorderRef.current?.hold(true)
        dragControls.cancel()
        settleRef.current(null)
      },
      onMove: (current, e, away) => {
        if (current.reorder) {
          current.reorder.move(e.clientY)
          return
        }
        if (!away || !current.held) return
        current.movedAfterHold = true
        current.reorder = reorderRef.current?.begin(rowKey, current.y) ?? null
        current.reorder?.move(e.clientY)
      },
      // Sets the mark before React Aria's own release listener sees the lift.
      onLift: (current) => {
        if ((current.held || current.locked || current.closing) && root.current) {
          gate?.mark(rowKey, root.current)
        }
        if (current.reorder) {
          current.reorder.end(true)
          current.reorder = null
        } else if (current.held && !current.movedAfterHold) {
          onLongPressRef.current?.(current.x, current.y)
        } else if (current.closing && !current.locked) settleRef.current(null)
      },
      onEnd: (current) => {
        current.reorder?.end(false)
        if (current.held) reorderRef.current?.hold(false)
      },
    },
    // The row is draggable for the mouse, and a browser may start its own drag from a touch
    // hold too, which this gesture already owns.
    { blocksNativeDrag: true },
  )

  // A gesture whose press was never reported leaves its mark; a later row under this key must
  // not inherit it.
  useEffect(() => () => gate?.unmark(rowKey), [gate, rowKey])

  useEffect(() => {
    if (!revealHint || reduceMotion) return
    let timer: ReturnType<typeof setTimeout> | null = null
    let slide: ReturnType<typeof animate> | null = null
    let stopped = false
    // A row the person opened or is swiping is theirs; the demonstration leaves it alone.
    const theirs = () => isOpenRef.current || gesture.current() !== null
    timer = setTimeout(() => {
      if (theirs()) return
      slide = animate(x, -FIRST_RUN_MOTION.rowSlide, SPRING)
      void slide.then(() => {
        if (stopped) return
        timer = setTimeout(() => {
          if (!theirs()) slide = animate(x, 0, SPRING)
        }, FIRST_RUN_MOTION.rowSlideHoldMs)
      })
    }, FIRST_RUN_MOTION.rowSlideDelayMs)
    return () => {
      stopped = true
      if (timer) clearTimeout(timer)
      if (slide && !theirs()) {
        slide.stop()
        animate(x, 0, SPRING)
      }
    }
  }, [revealHint, reduceMotion, x, isOpenRef, gesture])

  const onPointerDown = (event: ReactPointerEvent) => {
    // Pointer frames use hover actions; a mouse drag here belongs to text selection or reorder.
    // A pen on a touch layout holds and swipes as a finger does.
    const finger = event.pointerType === 'touch' || event.pointerType === 'pen'
    if (!finger || !event.isPrimary || event.button !== 0) return
    // A press on the selection mark is the list's, which selects along the marks from it.
    if ((event.target as Element).closest(SELECTION_MARK_SELECTOR)) return
    const closing = isOpenRef.current
    gesture.begin(
      event,
      { movedAfterHold: false, reorder: null, locked: false, closing },
      !closing && Boolean(onLongPressRef.current || reorderRef.current),
    )
    dragOrigin.current = x.get()
    lockedAxis.current = null
    dragControls.start(event)
  }

  const onDragEnd = (_event: unknown, info: PanInfo) => {
    // The content moves only once Motion locks the drag to x: it starts a drag at 3px, locks
    // past 10px, and checks y first. Any other drag leaves the row as the press decided, though
    // its offset and velocity can still be mostly sideways.
    if (lockedAxis.current !== 'x') {
      settle(openSideRef.current)
      return
    }
    const velocity = info.velocity.x
    // A flick closes a row open on the side it moves toward; otherwise it opens the side it
    // uncovers, where the row has actions there.
    const open = openSideRef.current
    if (velocity < -FLING_VELOCITY) settle(open !== 'leading' && width > 0 ? 'trailing' : null)
    else if (velocity > FLING_VELOCITY) {
      settle(open !== 'trailing' && leadingWidth > 0 ? 'leading' : null)
    } else {
      // Where the finger let go, not where the content is now: Motion starts its release
      // animation before this runs, so the content may already be on its way elsewhere.
      const released = dragOrigin.current + info.offset.x
      settle(
        width > 0 && released < -width / 2
          ? 'trailing'
          : leadingWidth > 0 && released > leadingWidth / 2
            ? 'leading'
            : null,
      )
    }
  }

  // An action pressed from the keyboard or a screen reader can take itself away, such as Play
  // First on the row it pins. The browser then drops focus to the page, so the row closes and
  // takes focus.
  const keepFocusInRow = useCallback(
    () =>
      queueMicrotask(() =>
        restoreFocusIfLost(() => {
          setOpen(null)
          root.current?.closest<HTMLElement>(LIST_ITEM_SELECTOR)?.focus()
        }),
      ),
    [setOpen],
  )

  /** The actions on one edge, which the content uncovers as it slides the other way. */
  const strip = (side: 'leading' | 'trailing', sideActions: RowAction[]) => (
    <motion.div
      data-swipe-actions={side}
      style={{ clipPath: side === 'trailing' ? revealedActionsClip : revealedLeadingClip }}
      className={`absolute inset-y-0 flex ${side === 'trailing' ? 'right-0' : 'left-0'}`}
      // Focus from the keyboard or assistive technology opens the row, so the focused action
      // is in view. React Aria's input modality, which every engine reports alike, is set by
      // its capture listener before this runs. Focus handed back after a tap leaves the row
      // as the tap left it, until a key is pressed there; capture, since an action's press
      // handling stops Enter and Space. Tab and Escape leave the row, so they open nothing.
      onFocus={() => {
        const modality = getInteractionModality()
        if (modality === 'keyboard' || modality === 'virtual') setOpen(side)
      }}
      onKeyDownCapture={(event) => {
        if (event.key !== 'Tab' && event.key !== 'Escape') setOpen(side)
      }}
      onBlur={(event) => {
        if (!event.currentTarget.contains(event.relatedTarget)) setOpen(null)
      }}
    >
      {sideActions.map(
        ({ id, label, shortLabel, icon: Icon, tone = 'neutral', disabled, onAction }, index) => (
          <SwipeAction
            key={id}
            onRemovedWhileFocused={keepFocusInRow}
            aria-label={label}
            // aria-disabled rather than disabled, so the action keeps focus and reads its reason.
            aria-disabled={disabled !== undefined || undefined}
            {...descriptionProps(`${reasonId}-${side}-${index}`, disabled)}
            onPress={(event) => {
              if (disabled !== undefined) return
              onAction()
              // A keyboard or screen reader press leaves focus here, so the row stays open to
              // keep the focused action in view.
              if (event.pointerType !== 'keyboard' && event.pointerType !== 'virtual') {
                settle(null)
              }
            }}
            style={{ width: SWIPE_ACTION_WIDTH }}
            className={`flex h-full flex-col items-center justify-center gap-0.5 px-1 focus-visible:-outline-offset-4! focus-visible:outline-current! aria-disabled:opacity-40 ${FILL[tone]}`}
          >
            <Icon className="size-5 shrink-0" aria-hidden />
            {/* Wraps rather than cut a long label short. */}
            <span className="t-caption max-w-full text-center break-words">
              {shortLabel ?? label}
            </span>
            <ControlDescription id={`${reasonId}-${side}-${index}`} text={disabled} />
          </SwipeAction>
        ),
      )}
    </motion.div>
  )

  return (
    <div
      ref={root}
      data-swipe={isOpen ? 'open' : 'closed'}
      // A browser menu mid-gesture would cut the hold short. Firefox on Android reports a touch
      // hold's menu event as a plain mouse event, so the gesture, not the event, decides.
      onContextMenu={(event) => {
        if (!gesture.current()) return
        event.preventDefault()
        event.stopPropagation()
      }}
      className="relative flex min-w-0 flex-1 self-stretch overflow-hidden"
    >
      {strip('trailing', actions)}
      {leadingActions.length > 0 && strip('leading', leadingActions)}
      <motion.div
        drag="x"
        dragControls={dragControls}
        dragListener={false}
        dragDirectionLock
        onDirectionLock={(axis) => {
          lockedAxis.current = axis
          const current = gesture.current()
          if (current) current.locked = true
        }}
        dragConstraints={{ left: -width * 1.5, right: leadingWidth * 1.5 }}
        dragElastic={0.1}
        dragMomentum={false}
        onDragEnd={onDragEnd}
        onPointerDown={onPointerDown}
        style={{ x, touchAction: 'pan-y' }}
        // The tints lie on a layer under the content so they can fade. The press tint waits a
        // beat, so a finger that lands only to scroll never flashes the row.
        className={`bg-page relative isolate flex min-w-0 flex-1 items-center gap-3 px-3 py-1.5 ${LONG_PRESS_SURFACE} group-data-[playing]:bg-[linear-gradient(var(--tint-subtle),var(--tint-subtle))] before:pointer-events-none before:absolute before:inset-0 before:-z-10 before:bg-(--tint) before:opacity-0 before:transition-opacity before:duration-(--dur-short) group-data-[current]:before:opacity-100 group-data-[pressed]:before:opacity-100 group-data-[pressed]:before:delay-75 group-data-[selected]:before:opacity-100`}
      >
        {children}
      </motion.div>
    </div>
  )
}
