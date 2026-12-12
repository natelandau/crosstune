import { X } from 'lucide-react'
import { flushSync } from 'react-dom'
import {
  useRef,
  useState,
  type KeyboardEvent,
  type MouseEvent,
  type PointerEvent as ReactPointerEvent,
  type SyntheticEvent,
} from 'react'
// eslint-disable-next-line no-restricted-imports -- Two-line pressable body that opens the playing recording, a row and not a button
import { Button as AriaButton } from 'react-aria-components'
import { useStampedDensity } from '../../platform/density'
import { Button } from '../../ui/Button'
import { CONTEXT_MENU_KEYS, isContextMenuKey } from '../../ui/contextMenuKey'
import { IconButton } from '../../ui/IconButton'
import { withKeyShortcuts } from '../../ui/keyShortcuts'
import { MenuAtPoint } from '../../ui/Menu'
import type { RowAction } from '../../ui/Row'
import { TuneStepGlyph } from '../../ui/player/queueGlyphs'
import { LONG_PRESS_SURFACE, useLongPress } from '../../ui/useLongPress'
import { QUEUE_POSITION } from './fullPlayerCopy'
import { NEXT_TUNE, PREVIOUS_TUNE } from './playerCopy'
import { CLOSE_PLAYER, OPEN_RECORDING } from './transportCopy'
import {
  CloseButton,
  LinkPlayToggle,
  MessageLine,
  PlaybackBadge,
  PlayToggle,
  RetryButton,
  TrackTitle,
  type BarProps,
} from './barParts'
import { transportNotice } from './transportNotice'
import { usePlaybackQueue } from './usePlaybackQueue'

/** How far a finger travels sideways across the bar to skip. */
const SKIP_SWIPE_PX = 48

/** Whether an event started on the bar itself, not in its menu, which React bubbles through it. */
function onBar(event: SyntheticEvent): boolean {
  return event.currentTarget.contains(event.target as Node)
}

/**
 * The bar's touch gestures. A sideways swipe skips: left goes to `next`, right to `previous`,
 * each only while given, and a mostly vertical one is left to the page. A press held still
 * for the long-press time and lifted in place calls `onHold` at the press point. Every press
 * handler inside the bar calls `takeLift` first, since the lift of a swipe or a hold would
 * otherwise press the control under it.
 */
function useBarGestures({
  next,
  previous,
  onHold,
}: {
  next: (() => void) | null
  previous: (() => void) | null
  onHold: (x: number, y: number) => void
}) {
  // Set by a swipe or a hold until the press its lift makes, the next touch, or a key clears
  // it. React Aria presses on the click that follows a touch, which can come well after the
  // lift, and after a hold it presses on its own timer.
  const liftPending = useRef(false)
  const press = useLongPress({
    onHold: () => void (liftPending.current = true),
    // A finger that moves after the hold opens nothing.
    onMove: (current, _event, away) => {
      if (away) current.held = false
    },
    onLift: (current, up) => {
      if (current.held) {
        onHold(current.x, current.y)
        return
      }
      // A lift after a hold that then moved is neither a swipe nor a tap.
      if (liftPending.current) return
      const dx = up.clientX - current.x
      const dy = up.clientY - current.y
      if (Math.abs(dx) < SKIP_SWIPE_PX || Math.abs(dx) < 2 * Math.abs(dy)) return
      // A swipe is never a tap, even with nothing to skip to.
      liftPending.current = true
      const skip = dx < 0 ? next : previous
      skip?.()
    },
    // No lift follows a cancelled pointer, so nothing is left to press for it.
    onCancel: () => void (liftPending.current = false),
  })

  const onPointerDownCapture = (event: ReactPointerEvent) => {
    if (!onBar(event)) return
    press.end()
    liftPending.current = false
    if (!event.isPrimary || event.button !== 0 || event.pointerType === 'mouse') return
    press.begin(event, {}, true)
  }
  return {
    handlers: {
      onPointerDownCapture,
      // A key press is never the lift of a gesture.
      onKeyDownCapture: () => void (liftPending.current = false),
    },
    /** Whether a touch gesture is under way. */
    active: () => press.current() !== null,
    /** Whether a press is the lift of a swipe or a hold, which then no longer counts. */
    takeLift: () => {
      if (!liftPending.current) return false
      liftPending.current = false
      return true
    },
  }
}

/**
 * Now playing on the phone: a card floating directly above the tab bar. The title leads over its
 * tune or source, or over where the queue is while one plays, then the speed and pitch badge,
 * then Previous Tune, Play and Pause (Stop for a link), and Next Tune while a queue plays, each
 * skip disabled while the queue has nowhere to go. A press on the body opens the full player, or
 * the page of playback a page started. A sideways swipe skips as those buttons do. Close Player
 * is in the bar's menu, which a long press, right-click, Shift+F10, or the ContextMenu key opens.
 */
export function PhoneBar({
  title,
  detail,
  transport,
  linkPlayback,
  onOpen,
  onClose,
  message,
  entering,
}: BarProps) {
  const density = useStampedDensity()
  const playback = usePlaybackQueue()
  const queue = playback.active
  const next = queue?.canGoNext ? playback.next : null
  const previous = queue?.canGoPrevious ? playback.previous : null
  const [menuAt, setMenuAt] = useState<{ x: number; y: number } | null>(null)
  const bar = useRef<HTMLDivElement>(null)
  const focusBar = () =>
    bar.current?.querySelector<HTMLElement>('button:not(:disabled)')?.focus({ preventScroll: true })
  const openMenu = (x: number, y: number) => {
    // A hold or a right-click leaves focus where it was, so the menu would hand it back to the
    // page on close; focusing the bar first makes the bar what it returns to.
    if (!bar.current?.contains(document.activeElement)) focusBar()
    setMenuAt({ x, y })
  }
  // Close Player chosen from the touch sheet, which closes the player once the sheet has left.
  const closePending = useRef(false)
  const closeFromMenu = () => {
    // The menu holds focus outside the bar, so the player would not know to hand focus back
    // to the control that opened it once the bar goes. The touch sheet keeps focus until its
    // exit ends, and closing the player under it would cut the exit short.
    if (density === 'touch') {
      closePending.current = true
      return
    }
    flushSync(() => setMenuAt(null))
    focusBar()
    onClose()
  }
  const onMenuClosed = () => {
    if (!closePending.current) return
    closePending.current = false
    focusBar()
    onClose()
  }
  const gestures = useBarGestures({ next, previous, onHold: openMenu })
  const frame = 'flex min-h-14 items-center gap-1 px-2 py-1'
  if (message) {
    return (
      <div data-phone-bar className={frame}>
        <MessageLine message={message} />
        <CloseButton onClose={onClose} />
      </div>
    )
  }
  const menu: RowAction[] = [{ id: 'close', label: CLOSE_PLAYER, icon: X, onAction: closeFromMenu }]
  const notice = transport ? transportNotice(transport) : null
  const subtitle = queue ? (
    // The name gives way first, so where the queue is stays in view.
    <span className="flex max-w-full min-w-0">
      <span className="truncate">{queue.name}</span>
      <span className="shrink-0 whitespace-pre">{QUEUE_POSITION(queue.position, queue.count)}</span>
    </span>
  ) : (
    detail
  )
  const lines = (
    <>
      <TrackTitle title={title} entering={entering} className="t-body max-w-full truncate" />
      {!notice && subtitle && (
        <span className="t-secondary text-secondary max-w-full truncate">{subtitle}</span>
      )}
    </>
  )
  // Held in place, disabled where the queue has nowhere to go, so Play never moves.
  const skipButton = (direction: 'previous' | 'next', skip: (() => void) | null) => (
    <IconButton
      data-focus-key={`${direction}-tune`}
      glyph={<TuneStepGlyph direction={direction} />}
      label={direction === 'next' ? NEXT_TUNE : PREVIOUS_TUNE}
      // Focusable while off, so a step to the last tune leaves focus on Next Tune.
      aria-disabled={skip === null}
      onPress={() => {
        if (!gestures.takeLift()) skip?.()
      }}
      aria-keyshortcuts={CONTEXT_MENU_KEYS}
    />
  )
  return (
    // Sideways moves are the bar's own; the page keeps vertical ones. A hold opens the menu, so
    // it must not select text or raise the browser's own menu.
    <div
      ref={bar}
      data-phone-bar
      className={`${frame} touch-pan-y ${LONG_PRESS_SURFACE}`}
      {...gestures.handlers}
      onContextMenu={(event: MouseEvent) => {
        if (!onBar(event)) return
        event.preventDefault()
        // A touch hold opens the menu on lift; the browser's own event would open it mid-hold.
        // Firefox on Android reports that event as a mouse's, so the gesture decides too.
        const { pointerType } = event.nativeEvent as PointerEvent
        const finger = pointerType === 'touch' || (pointerType === 'pen' && density === 'touch')
        if (finger || gestures.active()) return
        openMenu(event.clientX, event.clientY)
      }}
      onKeyDown={(event: KeyboardEvent<HTMLDivElement>) => {
        if (!onBar(event)) return
        if (!isContextMenuKey(event)) return
        event.preventDefault()
        const rect = event.currentTarget.getBoundingClientRect()
        openMenu(rect.left + 16, rect.top)
      }}
    >
      <div className="flex min-h-(--target) min-w-0 flex-1 flex-col justify-center px-2">
        {onOpen ? (
          <AriaButton
            aria-label={OPEN_RECORDING(title)}
            render={withKeyShortcuts(CONTEXT_MENU_KEYS)}
            onPress={() => {
              if (!gestures.takeLift()) onOpen()
            }}
            className="flex min-w-0 flex-col items-start text-start"
          >
            {lines}
          </AriaButton>
        ) : (
          lines
        )}
        {/* Outside the press target, whose name would hide it from a screen reader. */}
        {notice && (
          <span role="status" className="t-secondary text-secondary truncate">
            {notice}
          </span>
        )}
      </div>
      {transport &&
        (notice ? (
          <RetryButton
            transport={transport}
            ignorePress={gestures.takeLift}
            aria-keyshortcuts={CONTEXT_MENU_KEYS}
          />
        ) : (
          <PlaybackBadge transport={transport} />
        ))}
      {queue && skipButton('previous', previous)}
      {transport && (
        <PlayToggle
          transport={transport}
          ignorePress={gestures.takeLift}
          aria-keyshortcuts={CONTEXT_MENU_KEYS}
        />
      )}
      {linkPlayback && (
        <LinkPlayToggle
          playback={linkPlayback}
          ignorePress={gestures.takeLift}
          aria-keyshortcuts={CONTEXT_MENU_KEYS}
        />
      )}
      {queue && skipButton('next', next)}
      {/* Close Player for a screen reader on touch, which has neither the hold nor the keys.
          Never shown, and out of the Tab order, where the keys serve, so it names none. */}
      <span className="sr-only">
        {/* Button, not IconButton, whose tooltip would show on focus. */}
        <Button label={CLOSE_PLAYER} excludeFromTabOrder onPress={onClose} />
      </span>
      <MenuAtPoint
        label={title}
        items={menu}
        at={menuAt}
        onClose={() => setMenuAt(null)}
        onClosed={onMenuClosed}
      />
    </div>
  )
}
