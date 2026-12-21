import { createContext } from 'react'
import type { Key } from 'react-aria-components'
import type { MenuEntry } from './Menu'

/** What the user did to a row of a list, in terms a selection can act on. */
export type RowGesture =
  | { kind: 'toggle'; id: string } // Cmd-click or Ctrl-click, or a click or Space while selecting
  | { kind: 'toggleEach'; ids: string[] } // a key that reaches several rows, such as Shift-Space
  | { kind: 'check'; id: string } // the hover checkbox
  | { kind: 'range'; toId: string } // Shift-click
  | { kind: 'extend'; fromId: string; toId: string } // Shift with an arrow key
  | { kind: 'all' }
  | { kind: 'dragStart'; id: string }
  | { kind: 'dragTo'; id: string }
  | { kind: 'dragEnd' }

/** The actions on a list's whole selection, as the menu of a selected row shows them. */
export interface SelectionMenu {
  label: string
  items: MenuEntry[]
  /** Puts focus back on the screen when the list that held it is gone. */
  restoreFocus: () => void
}

export interface RowSelection {
  /** The list is selecting several rows, so each row shows its mark. */
  selecting: boolean
  onRowGesture?: (gesture: RowGesture) => void
  /**
   * Opens the one menu for every selected row at `at`, asked for from the row `id`. Returns
   * false, having opened nothing, when that row is not in a selection that has a menu.
   */
  openSelectionMenu: (id: Key, row: HTMLElement, at: { x: number; y: number }) => boolean
}

/** What a row needs to take part in selecting several rows; null in a list that reports no gestures. */
export const RowSelectionContext = createContext<RowSelection | null>(null)
