import type { LucideIcon } from 'lucide-react'
import { Check, ChevronRight } from 'lucide-react'
import { cloneElement, useCallback, useId, useRef, useState, type ReactElement } from 'react'
import { createPortal } from 'react-dom'
import {
  Header,
  Menu as AriaMenu,
  MenuItem,
  MenuSection,
  MenuTrigger,
  Popover,
  Separator,
  SubmenuTrigger,
  Text,
  type Key,
  type PopoverProps,
} from 'react-aria-components'
import { reportDialogLeft } from './dialogFocus'
import { LeaveReport } from './LeaveReport'
import { useLatest } from './useLatest'
import { useStampedDensity } from '../platform/density'
import type { RowAction } from './Row'
import { OverlayClaim } from './overlayClaim'
import { Sheet } from './Sheet'
import { OPTION_ROW, POPOVER_SURFACE } from './popoverClasses'

type Tone = NonNullable<RowAction['tone']>

interface MenuEntryBase extends Omit<RowAction, 'icon' | 'shortLabel' | 'disabled' | 'onAction'> {
  icon?: LucideIcon
  description?: string
  /** Present on a choice; true while it is the one chosen. */
  checked?: boolean
  disabled?: boolean
  /** Draws a separator before the item, so it starts a group of its own. */
  separatorBefore?: boolean
  /** Starts a named group with this choice, and every choice after it until the next header. */
  header?: string
  /** The name a screen reader reads in place of the label, when the label reads badly aloud. */
  accessibleName?: string
  /** Masks the item from session capture, such as a place name. */
  isMasked?: boolean
}

/** A menu item that runs an action. Any row action is one. */
export interface MenuActionEntry extends MenuEntryBase {
  onAction: () => void
  submenu?: never
}

/** A menu one item opens: beside the item on pointer, in place of the menu on touch. */
export interface Submenu {
  label: string
  items: MenuEntry[]
  choiceMode?: ChoiceMode
}

/** A menu item that opens a submenu instead of running an action. */
export interface MenuSubmenuEntry extends MenuEntryBase {
  submenu: Submenu
  onAction?: never
}

/**
 * A menu item. Any row action is one; a menu item can also go without an icon, carry a
 * description under its label, be a choice the menu marks, be disabled, or open a submenu.
 */
export type MenuEntry = MenuActionEntry | MenuSubmenuEntry

/** How a menu's choices are marked: one of them, or each on its own. */
export type ChoiceMode = 'single' | 'multiple'

/**
 * A menu's items, or a function that builds them, which runs only while the menu shows, for a
 * menu whose items cost work to build.
 */
export type MenuItems = MenuEntry[] | (() => MenuEntry[])

const itemsOf = (items: MenuItems): MenuEntry[] => (typeof items === 'function' ? items() : items)

/** A menu's surface. A menu longer than the room React Aria gives it scrolls. */
const MENU_SURFACE = `${POPOVER_SURFACE} overflow-y-auto p-1`

const TONE: Record<Tone, string> = {
  neutral: '',
  warning: 'text-warning',
  danger: 'text-danger',
}

/** Danger items go last so a stray tap lands on a harmless one; the rest keep their order. */
function partition(items: MenuEntry[], destructive: MenuEntry[]): [MenuEntry[], MenuEntry[]] {
  const marked = destructive.map((item) => ({ ...item, tone: 'danger' as const }))
  const all = [...items, ...marked]
  return [
    all.filter((item) => item.tone !== 'danger'),
    all.filter((item) => item.tone === 'danger'),
  ]
}

/** Items split into the groups their separators mark. */
function groups(items: MenuEntry[]): MenuEntry[][] {
  const out: MenuEntry[][] = []
  for (const item of items) {
    const last = out.at(-1)
    if (!last || item.separatorBefore || item.header) out.push([item])
    else last.push(item)
  }
  return out
}

/** Items in order, with each run of adjacent choices gathered into one group. */
function runs(items: MenuEntry[]): (MenuEntry | MenuEntry[])[] {
  const out: (MenuEntry | MenuEntry[])[] = []
  for (const item of items) {
    const last = out.at(-1)
    if (item.checked === undefined) out.push(item)
    else if (Array.isArray(last)) last.push(item)
    else out.push([item])
  }
  return out
}

/** The entry a path of submenu item ids leads to, or undefined once an id is gone. */
function submenuAt(items: MenuEntry[], path: string[]): Submenu | undefined {
  let submenu: Submenu | undefined
  let level = items
  for (const id of path) {
    submenu = level.find((item) => item.id === id)?.submenu
    if (!submenu) return undefined
    level = submenu.items
  }
  return submenu
}

function MenuList({
  label,
  items,
  destructive = [],
  choiceMode = 'multiple',
  onDone,
  onOpenSubmenu,
  autoFocus,
}: {
  label: string
  items: MenuItems
  destructive?: MenuEntry[]
  choiceMode?: ChoiceMode
  onDone: () => void
  /**
   * Opens a submenu item's menu in place of this one, as an action sheet does. Left out, a
   * submenu opens in a popover beside its item.
   */
  onOpenSubmenu?: (id: string) => void
  autoFocus?: boolean
}) {
  const [main, danger] = partition(itemsOf(items), destructive)
  const menuId = useId()
  // React Aria's focus on open looks past the choice sections, where a chosen item lives, so
  // the first item to take focus hands it on to a single choice's chosen item, as a select's
  // does. Once per open: a choice that changes while open, such as by sync, leaves focus be.
  const chosen = choiceMode === 'single' ? main.find((item) => item.checked)?.id : undefined
  const chosenRef = useLatest(chosen)
  const menuRef = useCallback(
    (menu: HTMLDivElement | null) => {
      if (!menu) return
      const onFocusIn = (event: FocusEvent) => {
        const target = event.target as HTMLElement
        if (!target.matches('[role^="menuitem"]')) return
        menu.removeEventListener('focusin', onFocusIn)
        const key = chosenRef.current
        // A submenu opened by hover first takes focus on the item under the pointer, which
        // keeps it, as moving it would pull the highlight away from the pointer.
        if (key === undefined || target.matches(':hover')) return
        const item = menu.querySelector<HTMLElement>(`[data-key="${CSS.escape(String(key))}"]`)
        // After this focus has finished its trip, or React Aria's handler for it, which runs
        // later, would take focus back.
        if (item && target !== item) queueMicrotask(() => item.focus())
      }
      menu.addEventListener('focusin', onFocusIn)
      return () => menu.removeEventListener('focusin', onFocusIn)
    },
    [chosenRef],
  )
  const run = (id: Key) => {
    const item = [...main, ...danger].find((entry) => entry.id === id)
    if (item?.submenu) {
      onOpenSubmenu?.(item.id)
      return
    }
    item?.onAction()
    onDone()
  }
  const renderItem = ({
    id,
    label: text,
    icon: Icon,
    tone = 'neutral',
    description,
    disabled,
    submenu,
    accessibleName,
    isMasked,
  }: MenuEntry) => (
    <MenuItem
      key={id}
      id={id}
      textValue={text}
      aria-label={accessibleName}
      isDisabled={disabled}
      className={`${OPTION_ROW} data-[disabled]:text-secondary ${TONE[tone]} ${isMasked ? 'ph-no-capture' : ''}`}
    >
      {({ isSelected }) => (
        <>
          {Icon && <Icon className="size-5 shrink-0" aria-hidden />}
          {description ? (
            <span className="flex min-w-0 flex-1 flex-col">
              {/* The label slot would name the item over its accessible name. */}
              {accessibleName ? <span>{text}</span> : <Text slot="label">{text}</Text>}
              <Text slot="description" className="t-secondary text-secondary">
                {description}
              </Text>
            </span>
          ) : (
            <span className="min-w-0 flex-1">{text}</span>
          )}
          {isSelected && <Check className="text-primary size-5 shrink-0" aria-hidden />}
          {submenu && <ChevronRight className="text-secondary size-5 shrink-0" aria-hidden />}
        </>
      )}
    </MenuItem>
  )
  const renderEntry = (entry: MenuEntry) =>
    entry.submenu && !onOpenSubmenu ? (
      <SubmenuTrigger key={entry.id}>
        {renderItem(entry)}
        <Popover placement="end top" className={MENU_SURFACE}>
          <MenuList
            label={entry.submenu.label}
            items={entry.submenu.items}
            choiceMode={entry.submenu.choiceMode}
            onDone={onDone}
          />
        </Popover>
      </SubmenuTrigger>
    ) : (
      renderItem(entry)
    )
  // A trigger labels its menu, which would name a sort menu for the current sort; pointing
  // aria-labelledby at the menu itself makes its own aria-label the name.
  return (
    <AriaMenu
      ref={menuRef}
      id={menuId}
      aria-label={label}
      aria-labelledby={menuId}
      autoFocus={autoFocus ? 'first' : undefined}
      onAction={run}
    >
      {groups(main).flatMap((group, index) => [
        ...(index > 0
          ? [<Separator key={`separator-${group[0]!.id}`} className="bg-border my-1 h-px" />]
          : []),
        ...runs(group).map((run) =>
          Array.isArray(run) ? (
            <MenuSection
              key={`choices-${run[0]!.id}`}
              selectionMode={choiceMode}
              selectedKeys={run.filter((item) => item.checked).map((item) => item.id)}
            >
              {run[0]!.header && (
                <Header className="t-secondary text-secondary px-3 pt-2 pb-1">
                  {run[0]!.header}
                </Header>
              )}
              {run.map(renderEntry)}
            </MenuSection>
          ) : (
            renderEntry(run)
          ),
        ),
      ])}
      {main.length > 0 && danger.length > 0 && <Separator className="bg-border my-1 h-px" />}
      {danger.map(renderEntry)}
    </AriaMenu>
  )
}

function MenuPopover({ children, onClose, ...props }: PopoverProps & { onClose: () => void }) {
  return (
    <Popover {...props} className={MENU_SURFACE}>
      {(renderProps) => (
        <>
          <OverlayClaim close={onClose} />
          <LeaveReport onLeave={reportDialogLeft} />
          {typeof children === 'function' ? children(renderProps) : children}
        </>
      )}
    </Popover>
  )
}

/**
 * A menu as a sheet from the bottom edge, with Cancel, shown while `isOpen`. A submenu item
 * swaps the sheet's content for its menu, with Back.
 */
export function ActionSheet({
  isOpen,
  onClose,
  onClosed,
  ...list
}: {
  isOpen: boolean
  onClose: () => void
  /** Runs once the sheet has left the page, its exit included. */
  onClosed?: () => void
  label: string
  items: MenuItems
  destructive?: MenuEntry[]
  choiceMode?: ChoiceMode
}) {
  // Ids, not the submenus, so a submenu shows its items' latest state.
  const [path, setPath] = useState<string[]>([])
  const submenu = path.length > 0 ? submenuAt(itemsOf(list.items), path) : undefined
  const openSubmenu = (id: string) => setPath((now) => [...now, id])
  return (
    <Sheet
      isOpen={isOpen}
      onOpenChange={(open) => {
        if (!open) onClose()
      }}
      title={submenu?.label ?? list.label}
      onBack={submenu ? () => setPath((now) => now.slice(0, -1)) : undefined}
      height="fit"
      onClosed={() => setPath([])}
    >
      <LeaveReport onLeave={onClosed} />
      {submenu ? (
        <MenuList
          key={path.join('/')}
          label={submenu.label}
          items={submenu.items}
          choiceMode={submenu.choiceMode}
          onDone={onClose}
          onOpenSubmenu={openSubmenu}
          autoFocus
        />
      ) : (
        <MenuList {...list} onDone={onClose} onOpenSubmenu={openSubmenu} autoFocus />
      )}
    </Sheet>
  )
}

/** What a touch menu sets on its trigger; a React Aria button takes all of it. */
export interface MenuTriggerProps {
  onPress?: () => void
  'aria-haspopup'?: boolean | 'menu' | 'dialog'
  'aria-expanded'?: boolean
}

/**
 * A menu of actions behind `trigger`: a popover on pointer, an action sheet with Cancel on
 * touch. `destructive` items follow a separator in the danger color. Items that carry
 * `checked` are choices, marked as `choiceMode` says.
 */
export function Menu({
  label,
  trigger,
  items,
  destructive = [],
  choiceMode,
  onOpenChange,
}: {
  label: string
  trigger: ReactElement<MenuTriggerProps>
  items: MenuItems
  destructive?: MenuEntry[]
  choiceMode?: ChoiceMode
  /** Called whenever the menu opens or closes, by a choice or not. */
  onOpenChange?: (open: boolean) => void
}) {
  const density = useStampedDensity()
  const [isOpen, setIsOpen] = useState(false)
  const setOpen = (open: boolean) => {
    setIsOpen(open)
    onOpenChange?.(open)
  }
  const close = () => setOpen(false)
  if (density === 'touch') {
    // Outside MenuTrigger, whose contexts would reach the menu inside the sheet.
    return (
      <>
        {cloneElement(trigger, {
          onPress: () => setOpen(true),
          'aria-haspopup': 'dialog',
          'aria-expanded': isOpen,
        })}
        <ActionSheet
          isOpen={isOpen}
          onClose={close}
          label={label}
          items={items}
          destructive={destructive}
          choiceMode={choiceMode}
        />
      </>
    )
  }
  return (
    <MenuTrigger isOpen={isOpen} onOpenChange={setOpen}>
      {trigger}
      <MenuPopover placement="bottom end" onClose={close}>
        <MenuList
          label={label}
          items={items}
          destructive={destructive}
          choiceMode={choiceMode}
          onDone={close}
          autoFocus
        />
      </MenuPopover>
    </MenuTrigger>
  )
}

/**
 * The menu a row opens from a right-click, Shift+F10, or a touch long press: a popover at the
 * point on pointer, an action sheet on touch. Shown while `at` is set.
 */
export function MenuAtPoint({
  label,
  entries,
  at,
  onClose,
  onClosed,
}: {
  label: string
  entries: MenuEntry[]
  at: { x: number; y: number } | null
  onClose: () => void
  /**
   * Runs once the menu has left the page, for work that must wait for that: the touch action
   * sheet's exit, or the end of a popover, which leaves at once.
   */
  onClosed?: () => void
}) {
  const density = useStampedDensity()
  const triggerRef = useRef<HTMLSpanElement>(null)
  if (density === 'touch') {
    return (
      <ActionSheet
        isOpen={at !== null}
        onClose={onClose}
        onClosed={onClosed}
        label={label}
        items={entries}
      />
    )
  }
  if (!at) return null
  return (
    <>
      {/* A real zero-size element at the point, since the popover observes its anchor's size. */}
      {/* Portaled so no transformed ancestor of the row re-bases its fixed position. */}
      {createPortal(
        <span
          ref={triggerRef}
          aria-hidden
          className="pointer-events-none fixed size-0"
          style={{ left: at.x, top: at.y }}
        />,
        document.body,
      )}
      <MenuPopover
        isOpen
        onOpenChange={(open) => {
          if (!open) onClose()
        }}
        triggerRef={triggerRef}
        placement="bottom start"
        onClose={onClose}
      >
        <LeaveReport onLeave={onClosed} />
        <MenuList label={label} items={entries} onDone={onClose} autoFocus />
      </MenuPopover>
    </>
  )
}
