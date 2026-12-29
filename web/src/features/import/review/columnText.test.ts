import { expect, it } from 'vitest'
import type { ColumnTarget } from '../table/targets'
import { shownValue } from './columnText'

it.each<[string, ColumnTarget, boolean, string]>([
  ['44960', 'learned_on', false, 'Feb 3, 2023'],
  ['44960.75', 'learned_on', false, 'Feb 3, 2023'],
  ['43498', 'learned_on', true, 'Feb 3, 2023'],
  ['44960', 'notes', false, '44960'],
  ['5/1/2019', 'learned_on', false, '5/1/2019'],
  // A day that no tune can hold is not imported, so it stays as it was written.
  ['99999', 'learned_on', false, '99999'],
])('shows %s in the column %s, counted from 1904: %s, as %s', (text, target, date1904, shown) => {
  expect(shownValue(text, target, date1904)).toBe(shown)
})
