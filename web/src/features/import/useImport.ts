import { useEffect, useMemo, useRef, useState } from 'react'
import { useConfirm } from '../../ui/Confirm'
import { useAction } from '../../ui/useAction'
import { useEndOnClose } from '../../ui/useEndOnClose'
import { useWindowFileDrop } from '../../ui/useFileDrop'
import { instrumentsFrom } from '../../domain/instruments'
import { holdMissingFileReload } from '../../platform/missingFileReload'
import { useAnalytics } from '../../usage/AnalyticsProvider'
import type { ImportEntry } from '../../usage/events'
import { DISCARD } from '../capture/recordCopy'
import { useSettingsRow } from '../settings/useSettingsRow'
import { DISCARD_IMPORT_MESSAGE, DISCARD_IMPORT_TITLE } from './importCopy'
import {
  currentPage,
  historyFrom,
  pageBack,
  pageForward,
  pageOpened,
  sourcePageOpened,
  START,
  type Basis,
  type FoundData,
  type FoundTable,
  type ImportPage,
  type ImportSource,
  type SourcePageName,
} from './importPages'
import { isPhoto, openImportFile, refusalOf } from './openImportFile'
import { readList } from './readList'
import { useReview, type ReviewSession } from './review/useReview'
import { chooseColumns, findHeaderRow, tunesFromTable, type ColumnChoice } from './table/columns'

export interface ImportSession {
  page: ImportPage
  canGoBack: boolean
  back: () => void
  /** Open the page of a source, with what the person did there before. */
  openSource: (name: SourcePageName) => void

  /**
   * Take what a source found and go on: tunes to the review, a table to its columns, a workbook
   * to its tabs. `basis` is what the data was read from, for `goForward`.
   */
  receive: (source: ImportSource, basis: Basis, found: FoundData) => void
  /**
   * Go to the page that Back left, with its edits, and return true. With a `basis`, only when
   * that page was made from it. Ask before reading the same data again.
   */
  goForward: (basis?: Basis) => boolean
  canGoForward: boolean

  text: string
  setText: (text: string) => void
  /** Read the pasted text and go on. */
  readPaste: () => void
  photos: readonly File[]
  /** Take files that were chosen or dropped, and open the page for their kind. */
  openFiles: (files: File[]) => void
  /** The read of the chosen file, for the button that shows it. Null once the person leaves. */
  fileRead: Promise<void> | null
  isDraggingFiles: boolean

  chooseTab: (index: number) => void
  /** What each column of the shown table holds. Empty on any other page. */
  columns: ColumnChoice[]
  canImportColumns: boolean
  importColumns: () => void

  review: ReviewSession

  /** True once there is something to lose, so closing asks first. */
  hasData: boolean
  error: string | null
  /** Start again at the sources. What the person gave to a source and did not import stays. */
  restart: () => void
  /** Close, after a question when there is something to lose. */
  cancel: () => void
  /** Answer a tap outside, Escape, or a device back press. */
  dismiss: () => void
  closing: boolean
}

const NO_COLUMNS: ColumnChoice[] = []

const HOLDS_FOUND: ReadonlySet<ImportPage['name']> = new Set(['tab', 'columns', 'review'])

/**
 * One import, from the choice of a source to the write: which page shows, what the person gave
 * so far, and the review. Opening starts a fresh import.
 */
export function useImport(open: boolean, entry: ImportEntry): ImportSession {
  const analytics = useAnalytics()
  const confirm = useConfirm()
  const fileAction = useAction()
  const [closing, setClosing] = useState(false)
  const active = open && !closing
  const settings = useSettingsRow(active)

  const [openedFor, setOpenedFor] = useState(false)
  const [history, setHistory] = useState(START)
  const [text, setText] = useState('')
  const [photos, setPhotos] = useState<readonly File[]>([])
  const [fileRead, setFileRead] = useState<Promise<void> | null>(null)
  const page = currentPage(history)

  const clearDrafts = () => {
    setText('')
    setPhotos([])
    setFileRead(null)
    fileAction.clear()
  }
  const review = useReview(active, ({ added, merged }) => {
    // Only what was added: a list given to another source is still to import.
    if (page.name === 'review' && page.source === 'paste') setText('')
    if (page.name === 'review' && page.source === 'photo') setPhotos([])
    setHistory(historyFrom({ name: 'done', added, merged }))
  })
  const reset = () => {
    setHistory(START)
    clearDrafts()
    review.reset()
  }

  if (open !== openedFor) {
    setOpenedFor(open)
    if (open) {
      setClosing(false)
      reset()
    }
  }

  // Reported once per opening.
  const reported = useRef(false)
  useEffect(() => {
    if (!open) reported.current = false
    else if (!reported.current) {
      reported.current = true
      analytics.send('import_started', { entry })
    }
  }, [open, entry, analytics])

  // A reload would lose the import. The page says itself that a reader did not load.
  useEffect(() => (active ? holdMissingFileReload() : undefined), [active])

  // Counts the moves, so a file that is read after the person went elsewhere is ignored.
  const moves = useRef(0)

  // The closing sheet keeps its last content, so what the person gave can go now.
  useEndOnClose(closing, () => {
    moves.current += 1
    reset()
  })

  const move = (change: (current: typeof history) => typeof history) => {
    moves.current += 1
    setFileRead(null)
    fileAction.clear()
    review.clearError()
    setHistory(change)
  }

  const columns = useMemo(
    () =>
      page.name === 'columns' && settings !== undefined
        ? chooseColumns(page.table.rows, instrumentsFrom(settings), page.headerRow)
        : NO_COLUMNS,
    [page, settings],
  )
  const canImportColumns =
    columns.some(({ target }) => target === 'title') &&
    !columns.some(({ target }) => target === 'choose_instrument')

  const openColumns = (source: ImportSource, basis: Basis, table: FoundTable) => {
    const headerRow = findHeaderRow(table.rows, table.fromMarkdown)
    move((current) => pageOpened(current, { name: 'columns', source, table, headerRow }, basis))
  }

  const receive = (source: ImportSource, basis: Basis, found: FoundData) => {
    if (found.kind === 'tunes') {
      review.start(found.tunes, found.listName)
      move((current) => pageOpened(current, { name: 'review', source }, basis))
      return
    }
    if (found.kind === 'table') {
      openColumns(source, basis, found.table)
      return
    }
    const { workbook, title } = found
    const [only, second] = workbook.tabs
    if (only && !second) openColumns(source, basis, tableOfTab(only.rows, workbook.date1904))
    else move((current) => pageOpened(current, { name: 'tab', source, workbook, title }, basis))
  }

  const goForward = (basis?: Basis) => {
    const next = pageForward(history, basis)
    if (next) move(() => next)
    return next !== null
  }

  const back = () => {
    if (!review.pending) move(pageBack)
  }

  const hasFound = history.visits.some((visit) => HOLDS_FOUND.has(visit.page.name))
  const hasData = text.trim() !== '' || photos.length > 0 || hasFound

  const isAsking = useRef(false)
  const askDiscard = async () => {
    if (isAsking.current) return false
    isAsking.current = true
    try {
      return await confirm({
        title: DISCARD_IMPORT_TITLE,
        message: DISCARD_IMPORT_MESSAGE,
        action: DISCARD,
      })
    } finally {
      isAsking.current = false
    }
  }

  /** Run a step that replaces the review, after a question when the person worked on it. */
  const replaceReview = async (step: () => void) => {
    if (review.isEdited) {
      if (!(await askDiscard())) return
      review.reset()
    }
    step()
  }

  const readFile = (file: File) => {
    move(() => sourcePageOpened(START, 'file'))
    const started = moves.current
    const read = fileAction.attempt(async () => {
      try {
        const found = await openImportFile(file)
        if (moves.current === started) receive('file', file, found)
      } catch (error) {
        // A person who has gone to another page no longer waits for this file.
        if (moves.current === started) throw error
      }
    })
    setFileRead(read)
  }

  const openFiles = (files: File[]) => {
    if (review.pending || isAsking.current || files.length === 0) return
    const refusal = refusalOf(files)
    if (refusal !== null) {
      fileAction.run(() => Promise.reject(new Error(refusal)))
      return
    }
    void replaceReview(() => {
      const [first] = files
      if (first && !isPhoto(first)) {
        readFile(first)
        return
      }
      move(() => sourcePageOpened(START, 'photos'))
      setPhotos((current) => [...current, ...files])
    })
  }
  const isDraggingFiles = useWindowFileDrop(active, openFiles)

  const cancel = async () => {
    if (review.pending) return
    if (!hasData || (await askDiscard())) setClosing(true)
  }

  return {
    page,
    canGoBack: history.at > 0,
    back,
    openSource: (name) => {
      const isAhead = history.visits[history.at + 1]?.page.name === name
      const step = () => move((current) => sourcePageOpened(current, name))
      if (isAhead) step()
      else void replaceReview(step)
    },
    receive,
    goForward,
    canGoForward: pageForward(history) !== null,
    text,
    // New text is the person's answer to a refused file.
    setText: (next) => {
      setText(next)
      fileAction.clear()
    },
    readPaste: () => {
      if (text.trim() === '' || goForward(text)) return
      void replaceReview(() =>
        receive('paste', text, { kind: 'tunes', tunes: readList(text).tunes }),
      )
    },
    photos,
    openFiles,
    fileRead,
    isDraggingFiles,
    chooseTab: (index) => {
      const tab = page.name === 'tab' ? page.workbook.tabs[index] : undefined
      if (page.name !== 'tab' || !tab || goForward(tab)) return
      const { source, workbook } = page
      void replaceReview(() => openColumns(source, tab, tableOfTab(tab.rows, workbook.date1904)))
    },
    columns,
    canImportColumns,
    importColumns: () => {
      if (page.name !== 'columns' || !canImportColumns || goForward(page)) return
      const { rows, date1904, otherTunes } = page.table
      const tunes = tunesFromTable(rows, columns, page.headerRow, {
        played: instrumentsFrom(settings),
        date1904,
      })
      receive(page.source, page, { kind: 'tunes', tunes: [...tunes, ...otherTunes] })
    },
    review,
    hasData,
    error: review.error ?? fileAction.error,
    restart: () => move(() => START),
    cancel: () => void cancel(),
    dismiss: () => {
      if (hasData && history.at > 0) back()
      else void cancel()
    },
    closing,
  }
}

function tableOfTab(rows: string[][], date1904: boolean): FoundTable {
  return { rows, fromMarkdown: false, date1904, otherTunes: [] }
}
