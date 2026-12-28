import { foldText } from '../../../text/fold'
import { repeatedTuneName } from '../importCopy'
import type { ReviewRow } from './reviewModel'

/** What to show for a row: its title, or the text it was read from when it has none. */
export const nameOf = ({ tune }: ReviewRow) => tune.title.trim() || tune.source.trim()

/** Names a row by its place in the list, counted from 1. */
export type NameOfPlace = (place: number) => string

/**
 * What the controls of each row call it, by the row's key. A row that shares its name says its
 * place in the list too, so no two rows have controls with the same name.
 */
export function accessibleNames(
  rows: readonly ReviewRow[],
  nameOfPlace: NameOfPlace,
): ReadonlyMap<string, string> {
  const folded = rows.map((row) => foldText(nameOf(row)))
  const counts = new Map<string, number>()
  for (const name of folded) counts.set(name, (counts.get(name) ?? 0) + 1)
  return new Map(
    rows.map((row, index) => {
      const name = nameOf(row)
      const isRepeated = (counts.get(folded[index] ?? '') ?? 0) > 1
      return [row.key, isRepeated ? repeatedTuneName(name, index + 1, nameOfPlace) : name]
    }),
  )
}
