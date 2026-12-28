import type { FoundTune } from './foundTune'
import type { Instrument } from '../../api/vocabulary'
import type { ColumnChoice } from './table/columns'
import type { Workbook } from './table/workbook'

/** The kind of place that the tunes of an import come from. */
export type ImportSource = 'photo' | 'google_sheets' | 'paste' | 'playlist' | 'file'

/** Rows and columns that a source gave, before the person checks the columns. */
export interface FoundTable {
  rows: string[][]
  fromMarkdown: boolean
  /** True when its dates count days from 1904, as in some workbooks. */
  date1904: boolean
  /** Tunes that were beside the table. They follow the tunes of its rows. */
  otherTunes: FoundTune[]
}

/** What the columns of a table are imported as, with the person's changes. */
export interface ColumnChoices {
  columns: readonly ColumnChoice[]
  /** The place of the row that holds the column names, or null when none does. */
  headerRow: number | null
  /** The instruments that were on in Settings as the columns were chosen. */
  played: ReadonlySet<Instrument>
}

/** What a source page found. A workbook leads to its tabs, a table to its columns. */
export type FoundData =
  | {
      kind: 'tunes'
      tunes: FoundTune[]
      /** The name for a new list, such as the playlist's. */
      listName?: string
      /** True for a list whose text the rules cannot read well enough on their own. */
      needsAI?: boolean
    }
  | { kind: 'table'; table: FoundTable }
  | { kind: 'workbook'; workbook: Workbook; title: string }

/** What a page's data was read from, such as the pasted text. Compared by identity. */
export type Basis = string | object

/** One page of the import, with the data that only it shows. */
export type ImportPage =
  | { name: 'source' | 'photos' | 'paste' | 'link' | 'sheets' | 'file' | 'reading' }
  | { name: 'permission'; kind: 'photos' | 'text' }
  | { name: 'tab'; source: ImportSource; workbook: Workbook; title: string }
  | {
      name: 'columns'
      source: ImportSource
      table: FoundTable
      /** Null until the instruments in Settings have been read. */
      choices: ColumnChoices | null
    }
  | { name: 'review'; source: ImportSource }
  | { name: 'edit'; row: string }
  | { name: 'set_for_all' }
  | { name: 'done'; added: number; merged: number }

export type SourcePageName = 'photos' | 'paste' | 'link' | 'sheets' | 'file'

interface Visit {
  page: ImportPage
  /** Null for a page that was not made from the data of the page before it. */
  basis: Basis | null
}

/**
 * The pages visited, with the ones that Back left still ahead, as in a browser. Continue on data
 * that did not change goes to the page ahead, with the person's edits.
 */
export interface PageHistory {
  visits: readonly Visit[]
  at: number
}

export function historyFrom(page: ImportPage): PageHistory {
  return { visits: [{ page, basis: null }], at: 0 }
}

export const START: PageHistory = historyFrom({ name: 'source' })

export function currentPage({ visits, at }: PageHistory): ImportPage {
  return visits[at]!.page
}

export function pageBack(history: PageHistory): PageHistory {
  return { ...history, at: Math.max(0, history.at - 1) }
}

/**
 * Put a changed copy of the current page in its place. A page ahead that was made from the page
 * as it was is no longer made from it.
 */
export function pageChanged({ visits, at }: PageHistory, page: ImportPage): PageHistory {
  return { visits: visits.map((visit, index) => (index === at ? { ...visit, page } : visit)), at }
}

/** Pages that only lead on, so Back from the next page passes them. */
const isPassing = ({ page }: Visit) => page.name === 'permission' || page.name === 'reading'

/** Go on to a new page, in place of any page ahead. */
export function pageOpened(
  { visits, at }: PageHistory,
  page: ImportPage,
  basis: Basis | null = null,
): PageHistory {
  const before = visits.slice(0, at + 1).filter((visit) => !isPassing(visit))
  return { visits: [...before, { page, basis }], at: before.length }
}

/** Go on to a source page, with what the person did there before when it is the page ahead. */
export function sourcePageOpened(history: PageHistory, name: SourcePageName): PageHistory {
  const ahead = history.visits[history.at + 1]
  return ahead?.page.name === name
    ? { ...history, at: history.at + 1 }
    : pageOpened(history, { name })
}

/** Go to the page ahead, or null when there is none, or none made from `basis`. */
export function pageForward(history: PageHistory, basis?: Basis): PageHistory | null {
  const ahead = history.visits[history.at + 1]
  if (!ahead || isPassing(ahead)) return null
  return basis === undefined || ahead.basis === basis ? { ...history, at: history.at + 1 } : null
}
