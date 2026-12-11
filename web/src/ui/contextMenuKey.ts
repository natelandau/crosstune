/** The keys that open a surface's context menu, as `aria-keyshortcuts` names them. */
export const CONTEXT_MENU_KEYS = 'Shift+F10 ContextMenu'

/** Whether a key press asks for a context menu: the ContextMenu key, or Shift+F10. */
export function isContextMenuKey(event: { key: string; shiftKey: boolean }): boolean {
  return event.key === 'ContextMenu' || (event.shiftKey && event.key === 'F10')
}
