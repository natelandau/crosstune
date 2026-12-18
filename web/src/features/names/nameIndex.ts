import { foldText } from '../../text/fold'
import { compareText, groupByFold } from '../../text/spelling'
import type { LocalRecording, LocalTune, LocalUserTune } from '../../db/types'

/** One name as the user's rows hold it, with where and how lately it is used. */
export type NameUse = {
  name: string
  recordings: number
  tunes: number
  lastUsedAt: string
}

const RECENT_COUNT = 5

// Each name's fold, kept once per NameUse: sorting and filtering compare folds many times.
const foldedNames = new WeakMap<NameUse, string>()

function foldedName(use: NameUse): string {
  let folded = foldedNames.get(use)
  if (folded === undefined) {
    folded = foldText(use.name)
    foldedNames.set(use, folded)
  }
  return folded
}

interface Mention {
  name: string
  kind: 'recording' | 'tune'
  /** The recording id or the tune id, so a row counts once per name. */
  rowId: string
  updatedAt: string
}

/**
 * Every name the live recordings, tunes, and learned-from lists hold, merged by fold, for the
 * name editor's suggestions and rename. Call it again whenever a row changes.
 */
export function nameIndex(input: {
  recordings: LocalRecording[]
  tunes: LocalTune[]
  userTunes: LocalUserTune[]
}): NameUse[] {
  const mentions: Mention[] = []
  for (const row of input.recordings) {
    if (row.deleted_at) continue
    for (const name of row.player_names) {
      mentions.push({ name, kind: 'recording', rowId: row.id, updatedAt: row.updated_at })
    }
  }
  for (const row of input.tunes) {
    if (row.deleted_at) continue
    for (const name of row.composer_names) {
      mentions.push({ name, kind: 'tune', rowId: row.id, updatedAt: row.updated_at })
    }
  }
  for (const row of input.userTunes) {
    if (row.deleted_at) continue
    for (const name of row.learned_from_names) {
      mentions.push({ name, kind: 'tune', rowId: row.tune_id, updatedAt: row.updated_at })
    }
  }
  return groupByFold(mentions, (mention) => mention.name).map(({ shown, members }) => {
    const rowIds = (kind: Mention['kind']) =>
      new Set(members.filter((m) => m.kind === kind).map((m) => m.rowId))
    const use = {
      name: shown,
      recordings: rowIds('recording').size,
      tunes: rowIds('tune').size,
      lastUsedAt: members.reduce((newest, m) => (m.updatedAt > newest ? m.updatedAt : newest), ''),
    }
    foldedNames.set(use, foldText(shown))
    return use
  })
}

/** Names in A to Z order by fold, ties by spelling, the same on every platform. */
export function compareNames(a: NameUse, b: NameUse): number {
  return compareText(foldedName(a), foldedName(b)) || compareText(a.name, b.name)
}

function without(index: readonly NameUse[], exclude: readonly string[]): NameUse[] {
  const excluded = new Set(exclude.map(foldText))
  return index.filter((use) => !excluded.has(foldedName(use)))
}

/** The names used most lately, for the editor's suggestions before anything is typed. */
export function recentNames(
  index: readonly NameUse[],
  exclude: readonly string[],
  count = RECENT_COUNT,
): NameUse[] {
  return without(index, exclude)
    .sort((a, b) => compareText(b.lastUsedAt, a.lastUsedAt) || compareNames(a, b))
    .slice(0, count)
}

/**
 * Names with a word that starts with the query. Names that start with it come first, then A to Z.
 */
export function matchNames(
  index: readonly NameUse[],
  query: string,
  exclude: readonly string[],
): NameUse[] {
  const needle = foldText(query)
  const startRank = (use: NameUse) => (foldedName(use).startsWith(needle) ? 0 : 1)
  return (
    without(index, exclude)
      // A query of several words matches from the start of any word on.
      .filter((use) => ` ${foldedName(use)}`.includes(` ${needle}`))
      .sort((a, b) => startRank(a) - startRank(b) || compareNames(a, b))
  )
}

/** How many names `allNames` lists, for a count that needs no order. */
export function countNames(index: readonly NameUse[], exclude: readonly string[]): number {
  return without(index, exclude).length
}

/** Every name A to Z, for the editor's full list. */
export function allNames(index: readonly NameUse[], exclude: readonly string[]): NameUse[] {
  return without(index, exclude).sort(compareNames)
}
