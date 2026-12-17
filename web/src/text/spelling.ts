import { foldText } from './fold'

/** UTF-16 code unit order, never a locale collator, so the Swift client orders the same. */
export function compareText(a: string, b: string): number {
  return a < b ? -1 : a > b ? 1 : 0
}

/** The trimmed spelling, or null for a value the fold calls blank. */
export function heldSpelling(value: string | null | undefined): string | null {
  const spelling = value?.trim()
  return spelling && foldText(spelling) !== '' ? spelling : null
}

/**
 * The values with each fold kept once, first spelling first and blanks dropped. Call it on one
 * row's names before counting, so a row counts once in each group it joins.
 */
export function distinctByFold(values: readonly string[]): string[] {
  const seen = new Set<string>()
  return values.filter((value) => {
    const key = foldText(value)
    if (key === '' || seen.has(key)) return false
    seen.add(key)
    return true
  })
}

export interface FoldGroup<T> {
  /** The spelling most members hold, ties to the first in UTF-16 code unit order. */
  shown: string
  members: T[]
}

/**
 * Items grouped the way the catalog filter matches their trimmed spelling, so a group's shown
 * spelling filters to exactly its members. A blank spelling joins no group.
 */
export function groupByFold<T>(
  items: readonly T[],
  spellingOf: (item: T) => string | null | undefined,
): FoldGroup<T>[] {
  const groups = new Map<string, { spellings: Map<string, number>; members: T[] }>()
  for (const item of items) {
    const spelling = heldSpelling(spellingOf(item))
    if (spelling === null) continue
    const key = foldText(spelling)
    const group = groups.get(key) ?? { spellings: new Map<string, number>(), members: [] }
    groups.set(key, group)
    group.spellings.set(spelling, (group.spellings.get(spelling) ?? 0) + 1)
    group.members.push(item)
  }
  return [...groups.values()].map(({ spellings, members }) => {
    const [shown] = [...spellings].sort(([a, x], [b, y]) => y - x || compareText(a, b))
    return { shown: shown![0], members }
  })
}
