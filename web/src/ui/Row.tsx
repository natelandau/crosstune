import { ArrowUpDown, Ellipsis, type LucideIcon } from 'lucide-react'
import {
  useCallback,
  useContext,
  useEffect,
  useId,
  useLayoutEffect,
  useRef,
  useState,
  type ReactNode,
} from 'react'
import {
  Button as AriaButton,
  GridListItem,
  ListStateContext,
  type Key,
} from 'react-aria-components'
import { ControlDescription } from './ControlDescription'
import { isContextMenuKey } from './contextMenuKey'
import { useStampedDensity } from '../platform/density'
import { useLatest } from './useLatest'
import { IconButton, type IconButtonProps, type IconButtonVariant } from './IconButton'
import { ActionSheet, Menu, MenuAtPoint } from './Menu'
import { actionEntries } from './sharedActions'
import { MORE } from './menuCopy'
import { ReorderContext } from './reorder'
import { RowSwipe } from './RowSwipe'
import { keepPress } from './keepPress'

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

/** Set `name` on the row element while `value` is defined, and remove it after. */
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

function useRowAttribute(row: HTMLElement | null, name: string, value: string | undefined) {
  useEffect(() => {
    if (!row || value === undefined) return
    row.setAttribute(name, value)
    return () => row.removeAttribute(name)
  }, [row, name, value])
}

/**
 * A list row. Pointer actions lie over the trailing edge, transparent until hover or focus
 * within; opacity, unlike visibility, keeps them in the tab order and the accessibility tree. On touch they sit
 * behind the content and a left swipe reveals them; `leadingActions` sit behind its leading
 * edge, and a right swipe reveals them. `more` adds a More action that opens those items as a
 * menu. Right-click, Shift+F10, the ContextMenu key, or a touch long press opens
 * `menu ?? actions` at the pointer or the row.
 */
export function Row({
  id,
  textValue,
  description,
  leading,
  title,
  detail,
  trailing,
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
  current = false,
  chosen = false,
  revealHint = false,
}: {
  id: Key
  textValue: string
  /** Read after the row's name, and never shown. */
  description?: string
  leading?: ReactNode
  title: string
  detail?: ReactNode
  trailing?: ReactNode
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
  const [anchor, setAnchor] = useState<{ x: number; y: number } | null>(null)
  // Touch only: the pointer's More is a menu button of its own.
  const [moreOpen, setMoreOpen] = useState(false)
  const items = menu ?? actions
  // State, not a ref: the collection mounts the real row element after this component's first effect.
  const [row, setRow] = useState<HTMLDivElement | null>(null)
  const openAt = (x: number, y: number) => {
    if (items.length === 0) return
    // A touch hold leaves focus where it was, so the sheet would hand it back to the page on
    // close; focusing the row first makes the row what it returns to.
    if (density === 'touch') row?.focus()
    setAnchor({ x, y })
  }
  const openAtRef = useLatest(openAt)

  // A hover action can take itself away when pressed, such as Play First on the row it pins.
  // The browser then drops focus to the page, so it moves to the next button or the row.
  const hoverActions = useRef<HTMLDivElement>(null)
  const rowRef = useLatest(row)
  const keepFocusInRow = useCallback(
    () =>
      queueMicrotask(() => {
        if (document.activeElement && document.activeElement !== document.body) return
        const next = hoverActions.current?.querySelector('button')
        if (next) next.focus()
        else rowRef.current?.focus()
      }),
    [rowRef],
  )
  const hasMenuRef = useLatest(items.length > 0)

  // GridListItem does not forward key handlers to its row element.
  useEffect(() => {
    if (!row) return
    const onKeyDown = (event: KeyboardEvent) => {
      if (event.target !== row) return
      if (!isContextMenuKey(event)) return
      // With no menu to show, the keys keep their browser meaning.
      if (!hasMenuRef.current) return
      event.preventDefault()
      const rect = row.getBoundingClientRect()
      openAtRef.current(rect.left + 16, rect.bottom)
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
  }, [row, openAtRef, hasMenuRef])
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
  const titleText = (
    <span
      data-row-title
      className={`t-body min-w-0 break-words break-keep ${accentTitle ? 'text-accent' : ''}`}
      style={titleTransition ? { viewTransitionName: titleTransition } : undefined}
    >
      {title}
    </span>
  )
  const content = (
    <>
      {leading}
      {stacked ? (
        <div className="flex min-w-0 flex-1 flex-col py-1.5">
          <span className="flex min-w-0 items-center gap-1.5">
            {titleText}
            {titleEnd}
          </span>
          {detail && <div className="t-secondary text-secondary min-w-0">{detail}</div>}
        </div>
      ) : (
        // On pointer the detail sits beside the title only when both fit on one line. Otherwise
        // it wraps to a line of its own, which its zero height keeps out of the box, so the
        // clip hides it and it never shows as a fragment. The title wraps to as many lines as
        // it needs. The margin centers a one-line title in the row's target height and
        // spaces a longer one from the row's edges.
        <div
          data-row-line
          className={
            touch
              ? 'flex min-w-0 flex-1 flex-col'
              : 't-body my-[max(0px,calc((var(--target)-1lh)/2))] flex min-w-0 flex-1 flex-wrap items-baseline gap-x-3 overflow-hidden'
          }
        >
          {titleText}
          {detail && (
            <span
              data-row-detail
              className={`t-secondary text-secondary min-w-0 ${touch ? 'truncate' : 'h-0 whitespace-nowrap'}`}
            >
              {detail}
            </span>
          )}
        </div>
      )}
      {touch && trailing}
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
        openAt(event.clientX, event.clientY)
      }}
      ref={setRow}
      data-playing={playing || undefined}
      data-current={current || undefined}
      data-new={fresh || undefined}
      data-dimmed={dimmed || undefined}
      className={`group relative flex min-h-(--target) cursor-default items-center rounded-(--radius) transition-[box-shadow,background-color] duration-(--dur-short) ease-(--ease) data-[lifted]:shadow-(--shadow-float) data-[reordering]:z-10 ${
        touch
          ? 'overflow-hidden'
          : `data-[selected]:bg-tint data-[current]:bg-tint data-[pressed]:bg-tint! data-[reordering]:bg-page! gap-3 px-3 py-0 data-[current]:[--row-tint:var(--tint)] data-[pressed]:[--row-tint:var(--tint)] data-[reordering]:bg-[linear-gradient(var(--row-tint),var(--row-tint))] data-[selected]:[--row-tint:var(--tint)] ${playing ? 'bg-(--tint-subtle) [--row-tint:var(--tint-subtle)]' : 'not-data-[selected]:not-data-[current]:hover:bg-tint-subtle [--row-tint:transparent] not-data-[selected]:not-data-[current]:hover:[--row-tint:var(--tint-subtle)]'}`
      } ${dimmed ? 'text-primary [--text-primary:var(--text-secondary)]' : ''}`}
    >
      {touch ? (
        // Keyed, since a virtualized list hands one row's element to another as it scrolls, and
        // a swipe's offset must not carry over.
        <RowSwipe
          key={id}
          rowKey={id}
          actions={swipeActions}
          leadingActions={leadingActions}
          onLongPress={items.length > 0 ? openAt : undefined}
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
          {(trailing || actions.length > 0 || more.length > 0) && (
            <div className="relative flex max-w-1/2 shrink-0 items-center self-stretch">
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
              {trailing}
            </div>
          )}
        </>
      )}
      <ControlDescription id={descriptionId} text={description} />
      {items.length > 0 && (
        <KeepFromRow>
          <MenuAtPoint label={title} items={items} at={anchor} onClose={() => setAnchor(null)} />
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
