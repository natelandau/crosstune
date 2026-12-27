import type { ImportPage } from './importPages'

/** On the button that opens a page of the review, to give it the focus when that page is left. */
export const OPENER = 'data-opens'

/** What the button that opens `page` is marked with, or null for a page that no button marks. */
export function openerMark(page: ImportPage): string | null {
  switch (page.name) {
    case 'edit':
      return `edit-${page.row}`
    case 'set_for_all':
      return page.name
    default:
      return null
  }
}
