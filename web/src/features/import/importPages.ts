import type { FoundTune } from './foundTune'
import type { Instrument } from '../../api/vocabulary'
import type { ImportReader, ImportSource } from '../../usage/events'
import type { PlaylistService } from './sources/playlistLink'
import type { TableRow } from './table/cells'
import type { ColumnChoice } from './table/columns'
import type { Workbook } from './table/workbook'

/**
 * What tells one read of a source from another, so analytics counts each once: the key of a text,
 * which is the same each time it is read, or the object that any other source gave.
 */
export type ReadKey = string | object

/** Rows and columns that a source gave, before the person checks the columns. */
export interface FoundTable {
  /** Without one, the table itself is the key. */
  readKey?: ReadKey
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
  /** The columns whose values were all found to name their instrument. */
  namedTuningColumns: ReadonlySet<number>
}

/** The columns of a found table, and the only place that holds what they are imported as. */
export interface ColumnsPageData {
  name: 'columns'
  source: ImportSource
  table: FoundTable
  /** Null until the instruments in Settings have been read. */
  choices: ColumnChoices | null
}

export interface ReviewPageData {
  name: 'review'
  source: ImportSource
  /** The columns that the tunes were read with, or null for tunes that no table gave. */
  columns: ColumnsPageData | null
  /** The table's row of each tune, in the order of the tunes. */
  tableRows: readonly TableRow[]
  /** The service of the playlist that the tunes are the tracks of. */
  playlistService?: PlaylistService
  /** True for a list that AI should have read and did not, which the page says. */
  isReadWithoutAI?: boolean
  /** The list, when Continue on the same text sends it to AI again. */
  unansweredList?: TextForAI
}

/** Tunes that a source found with no table. */
export interface FoundTunes {
  kind: 'tunes'
  tunes: FoundTune[]
  /** What read them, for analytics. */
  reader: ImportReader
  /** Without one, the tunes themselves are the key. */
  readKey?: ReadKey
  /** The service of the playlist that the tunes are the tracks of. */
  playlistService?: PlaylistService
  /** The name for a new list, such as the playlist's. */
  listName?: string
  /** At least how many more tunes the source holds past the import limit, which were not read. */
  unreadCount?: number
  /** The text of a list that the rules cannot read well enough on their own. */
  textForAI?: string
  /** True once such a list goes on with the tunes of the rules, unless the person chose that. */
  isReadWithoutAI?: boolean
  /** Such a list that AI gave no answer for, and that can be sent again. */
  unansweredList?: TextForAI
}

/** A list for AI to read, with where it came from and what the rules read. */
export interface TextForAI {
  source: ImportSource
  /** The text's key. */
  basis: string
  text: string
  /** For a person who does not allow AI, or a read that gives nothing. */
  found: FoundTunes
  /** True when the review of `found` is ahead, and stays there until AI gives tunes. */
  isTriedAgain?: boolean
}

/** What a source page found. A workbook leads to its tabs, a table to its columns. */
export type FoundData =
  | FoundTunes
  | { kind: 'table'; table: FoundTable }
  | { kind: 'workbook'; workbook: Workbook; title: string }

/** What a page's data was read from, such as the pasted text. Compared by identity. */
export type Basis = string | object

/** One page of the import, with the data that only it shows. */
export type ImportPage =
  | { name: 'source' | 'photos' | 'paste' | 'link' | 'sheets' | 'file' }
  | { name: 'reading'; what: 'links' | 'photos' | 'playlist' | 'text' }
  | { name: 'permission'; kind: 'photos' }
  | { name: 'permission'; kind: 'text'; list: TextForAI }
  | { name: 'tab'; source: ImportSource; workbook: Workbook; title: string }
  | ColumnsPageData
  | ReviewPageData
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
  const left = passingPageLeft(history)
  return left === history ? { ...history, at: Math.max(0, history.at - 1) } : left
}

/**
 * Put a changed copy of the current page in its place. A page ahead that was made from the page
 * as it was is no longer made from it.
 */
export function pageChanged({ visits, at }: PageHistory, page: ImportPage): PageHistory {
  return { visits: visits.map((visit, index) => (index === at ? { ...visit, page } : visit)), at }
}

/** Put a changed copy of the current page in its place, and leave out the pages ahead. */
export function lastPageChanged(history: PageHistory, page: ImportPage): PageHistory {
  const { visits, at } = pageChanged(history, page)
  return { visits: visits.slice(0, at + 1), at }
}

/**
 * Put a review of the same table, with other columns, in place of the current review and the
 * pages ahead, which show its tunes.
 */
export function reviewReplaced(history: PageHistory, page: ReviewPageData): PageHistory {
  const { visits, at } = history
  const { columns } = page
  return {
    at,
    visits: visits.slice(0, at + 1).map((visit, index) => {
      if (index === at) return { page, basis: columns }
      return index === at - 1 && columns && visit.page.name === 'columns'
        ? { ...visit, page: columns }
        : visit
    }),
  }
}

/** Leave out the review and the pages after it, once its tunes are given up. */
export function reviewLeftOut(history: PageHistory): PageHistory {
  const place = history.visits.findIndex(({ page }) => page.name === 'review')
  if (place < 0) return history
  return { visits: history.visits.slice(0, place), at: Math.min(history.at, place - 1) }
}

/** The review that Back left ahead of the current page, or null when there is none. */
export function reviewAhead({ visits, at }: PageHistory): ReviewPageData | null {
  const ahead = visits[at + 1]?.page
  return ahead?.name === 'review' ? ahead : null
}

/**
 * Return to the file page when the review of a list from a text file is ahead of it, so the same
 * text chosen again can lead back to that review. Null with no such review.
 */
export function textFileReturned(current: PageHistory): PageHistory | null {
  const { visits } = passingPageLeft(current)
  const at = visits.findIndex(({ page }) => page.name === 'file')
  const history = { visits: visits.slice(0, at + 2), at }
  // Only a list has its text as the basis. Any other file is its own basis.
  return at >= 0 && reviewAhead(history) && typeof visits[at + 1]?.basis === 'string'
    ? history
    : null
}

/** Go to the review ahead, with what a new try to read its list with AI gave. */
export function unansweredReviewOpened(
  current: PageHistory,
  { isReadWithoutAI, unansweredList }: FoundTunes,
): PageHistory {
  const history = passingPageLeft(current)
  const review = reviewAhead(history)
  return review
    ? pageChanged(
        { ...history, at: history.at + 1 },
        { ...review, isReadWithoutAI, unansweredList },
      )
    : current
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

/** Leave a page that only leads on, back to the page before it. The pages ahead stay. */
export function passingPageLeft(history: PageHistory): PageHistory {
  const { visits, at } = history
  const visit = visits[at]
  if (!visit || !isPassing(visit)) return history
  return { visits: visits.filter((_, index) => index !== at), at: at - 1 }
}

/** Go on to a page that only leads on, and keep the pages ahead for a person who returns. */
export function passingPageOpened(history: PageHistory, page: ImportPage): PageHistory {
  const { visits, at } = passingPageLeft(history)
  return {
    visits: [...visits.slice(0, at + 1), { page, basis: null }, ...visits.slice(at + 1)],
    at: at + 1,
  }
}

/** Go on to a source page, with what the person did there before when it is the page ahead. */
export function sourcePageOpened(current: PageHistory, name: SourcePageName): PageHistory {
  const history = passingPageLeft(current)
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
