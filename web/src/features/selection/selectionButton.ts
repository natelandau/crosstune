import type { LucideIcon } from 'lucide-react'
import type { MenuEntry } from '../../ui/Menu'
import type { MenuItem } from '../../ui/menuTypes'
import { menuEntries } from '../../ui/sharedActions'

/** The id of the button whose menu holds the actions that have no button of their own. */
export const MORE_BUTTON_ID = 'more'

/** One action of a selection bar: a button, or a menu when it carries `menu`. */
export interface SelectionButton {
  id: string
  label: string
  icon: LucideIcon
  /** The phone's caption, when shorter than the label it must start the label with. */
  caption?: string
  /** How a menu colors the action; the bar draws every button alike. */
  tone?: MenuItem['tone']
  onPress?: () => void
  menu?: MenuItem[]
  /** Why the button cannot be used right now; it stays in the bar, disabled, with this reason. */
  disabled?: string
}

/**
 * A selection bar's buttons as the menu of a selected row, so the two always offer the same
 * actions. A button's menu becomes a submenu, and More's items follow as items of their own.
 */
export function selectionMenuEntries(buttons: readonly SelectionButton[]): MenuEntry[] {
  return buttons.flatMap(({ id, label, icon, tone, disabled, menu, onPress }): MenuEntry[] => {
    if (!menu) return menuEntries([{ label, icon, tone, disabled, onPress: () => onPress?.() }])
    const items = menuEntries(menu)
    if (id === MORE_BUTTON_ID) return items
    return [
      {
        id: label,
        label,
        icon,
        description: disabled,
        disabled: disabled !== undefined,
        submenu: { label, items },
      },
    ]
  })
}
