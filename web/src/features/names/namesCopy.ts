/** The name editor's field label, and the rename dialog's. */
export const NAME_LABEL = 'Name'
export const NAME_PLACEHOLDER = 'add a name…'
export const NAME_HELP = 'Press Return or type a comma to add a name.'
/** Where the capsules go while the list holds no names. */
export const NO_NAMES = 'No names yet.'
/** Heard only: why the Name field is disabled once the list holds the most names it can. */
export const LIST_FULL = 'This list holds the most names it can. Remove a name to add another.'

/** The suggestions' title while the field is empty. */
export const USED_BEFORE = 'Used Before'
/** The suggestions' title while the field holds text. */
export const MATCHES = 'Matches'
/** The suggestions' title once every name shows. */
export const ALL_NAMES = 'All Names'
export const showAllNames = (count: number) => `Show All ${count} Names…`
export const addName = (text: string) => `Add "${text}"`
export const removeName = (name: string) => `Remove ${name}`
/** Heard only: the capsule a Backspace in the empty field picked, which a second removes. */
export const nameSelected = (name: string) => `${name} selected`
/** Heard only: the name a removal took out of the list. */
export const nameRemoved = (name: string) => `${name} removed`

export const renameTitle = (name: string) => `Rename "${name}"`
export const CHANGE_EVERYWHERE = 'Change Everywhere'
export const CHANGE_HERE_ONLY = 'Change Here Only'

const counted = (count: number, one: string, many: string) => `${count} ${count === 1 ? one : many}`

/** Where a name is used, leaving out a kind of row that holds none of it. */
export function usedOn(recordings: number, tunes: number): string {
  const places = [
    ...(recordings > 0 ? [counted(recordings, 'recording', 'recordings')] : []),
    ...(tunes > 0 ? [counted(tunes, 'tune', 'tunes')] : []),
  ]
  return `Used on ${places.join(' and ')}.`
}

export const EVERYWHERE_NOTE = 'Change Everywhere fixes it on all of them.'
export const mergeNote = (name: string) =>
  `${name} is already a name, so Change Everywhere merges the two.`
