import { foldText } from './fold'

/** The characters a stored name never holds, where typed or pasted text breaks into names. */
export const NAME_BREAK = /[,;\r\n]/
// A joining word splits only with whitespace on both sides, so "Anderson" and "AC/DC" stay whole.
// The lookahead leaves the trailing whitespace for the next match, so "Ada & & Ben" splits twice.
const NAME_JOINER = /\s+(?:and|&|\+|\/)(?=\s)/i

/** Names to add and names to remove, as one edit of a name list. */
export type NameListChange = { add: string[]; remove: string[] }

/**
 * A list of names as the editor stores it: broken at commas, semicolons, and line breaks,
 * trimmed, single-spaced, blanks dropped, and the first of names that fold the same kept. Call it
 * on every list before it is saved so all clients agree on what a name is.
 */
export function tidyNames(names: readonly string[]): string[] {
  const seen = new Set<string>()
  const tidy: string[] = []
  for (const entry of names) {
    for (const piece of entry.split(NAME_BREAK)) {
      const name = piece.trim().replace(/\s+/g, ' ')
      const key = foldText(name)
      if (key === '' || seen.has(key)) continue
      seen.add(key)
      tidy.push(name)
    }
  }
  return tidy
}

/**
 * The names with each later one that folds the same as an earlier one dropped. Call it to count a
 * stored list's names once each: a stored list is already tidy, so it needs no tidying again.
 */
export function distinctNames(names: readonly string[]): string[] {
  const seen = new Set<string>()
  return names.filter((name) => {
    const key = foldText(name)
    if (seen.has(key)) return false
    seen.add(key)
    return true
  })
}

/**
 * The names in older free text, such as a players field written before name lists. Also breaks
 * at "and", "&", "+", and "/" between spaces. Never use it on text typed into a name editor.
 */
export function splitNameText(text: string | null | undefined): string[] {
  if (!text) return []
  return tidyNames(text.split(NAME_BREAK).flatMap((part) => ` ${part} `.split(NAME_JOINER)))
}

/** Whether two names are one name: equal folds, so case and accents never tell them apart. */
export function sameName(a: string, b: string): boolean {
  return foldText(a) === foldText(b)
}

/**
 * The names joined as a text column, stopping before the first name that would pass `limit`
 * so a name is never cut. Null when no name fits. Call it to keep a text column in step with a list.
 * The limit counts code points, as the API's column limit does, so an emoji counts once.
 */
export function nameListText(names: readonly string[], limit: number): string | null {
  let text = ''
  for (const name of names) {
    const next = text === '' ? name : `${text}, ${name}`
    if ([...next].length > limit) break
    text = next
  }
  return text === '' ? null : text
}

/**
 * The list with the `remove` names taken out, then the `add` names appended and tidied. A removed
 * name that an added one folds the same as is a respelling, so the new spelling takes its place.
 */
export function applyNameChange(names: readonly string[], change: NameListChange): string[] {
  const kept = names.flatMap((name) => {
    if (!change.remove.some((gone) => sameName(gone, name))) return [name]
    const respelled = change.add.find((added) => sameName(added, name))
    return respelled === undefined ? [] : [respelled]
  })
  return tidyNames([...kept, ...change.add])
}

/**
 * The list with every name that matches `from` swapped for `to`, in place. A name that now
 * repeats another keeps only its first position.
 */
export function replaceName(names: readonly string[], from: string, to: string): string[] {
  return tidyNames(names.map((name) => (sameName(name, from) ? to : name)))
}
