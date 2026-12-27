import { useEffect, useMemo, useRef, useState } from 'react'
import { useConfirm } from '../../ui/Confirm'
import { useAction } from '../../ui/useAction'
import { useEndOnClose } from '../../ui/useEndOnClose'
import { useWindowFileDrop } from '../../ui/useFileDrop'
import { useLatest } from '../../ui/useLatest'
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
import { ImportReadError } from './importReadError'
import { isPhoto, openImportFile, readErrorMessage, refusalOf } from './openImportFile'
import { readList } from './readList'
import { replaceNullCharacters } from './replaceNullCharacters'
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
  /** Open the page that edits one row of the review. */
  editTune: (row: string) => void
  openSetForAll: () => void

  /** True once there is something to lose, so closing asks first. */
  hasData: boolean
  error: string | null
  /** Changes each time files or a text are refused, also for the same reason, to announce `error` again. */
  refusalId: number
  /** Start again at the sources. What the person gave to a source and did not import stays. */
  restart: () => void
  /** Close, after a question when there is something to lose. */
  cancel: () => void
  /** Answer a tap outside, Escape, or a device back press. */
  dismiss: () => void
  closing: boolean
}

const NO_COLUMNS: ColumnChoice[] = []

/** Why files or a pasted text were refused. */
interface Refusal {
  reason: string
  /** Different for each refusal, so its message is announced again. */
  id: number
}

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
  // Why the last files or text were refused. Apart from the read's error, which a new read clears.
  const [refusal, setRefusal] = useState<Refusal | null>(null)
  const refusals = useRef(0)
  const [fileRead, setFileRead] = useState<Promise<void> | null>(null)
  const page = currentPage(history)

  const clearFileErrors = () => {
    setRefusal(null)
    fileAction.clear()
  }
  const clearDrafts = () => {
    setText('')
    setPhotos([])
    setFileRead(null)
    clearFileErrors()
  }
  const review = useReview(active, ({ added, merged }) => {
    // Only what was added: a list given to another source is still to import.
    if (page.name === 'review' && page.source === 'paste') setText('')
    if (page.name === 'review' && page.source === 'photo') setPhotos([])
    clearFileErrors()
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
    clearFileErrors()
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

  // The answer to the question on screen, null when there is none.
  const question = useRef<Promise<boolean> | null>(null)
  const askDiscard = async () => {
    if (question.current) return false
    question.current = confirm({
      title: DISCARD_IMPORT_TITLE,
      message: DISCARD_IMPORT_MESSAGE,
      action: DISCARD,
    }).finally(() => {
      question.current = null
    })
    return question.current
  }

  /** Run a step that replaces the review, after a question when the person worked on it. */
  const replaceReview = async (step: () => void) => {
    if (review.isEdited) {
      if (!(await askDiscard())) return
      review.reset()
    }
    step()
  }

  const refuse = (reason: string) => {
    refusals.current += 1
    setRefusal({ reason, id: refusals.current })
  }

  const refusalRef = useLatest(refusal)
  const readFile = (file: File) => {
    move(() => sourcePageOpened(START, 'file'))
    const started = moves.current
    /** Whether the person left the read, after the answer when a question is on screen. */
    const isAbandoned = async () => ((await question.current) ?? false) || moves.current !== started
    const read = fileAction.attempt(async () => {
      let found: FoundData
      try {
        found = await openImportFile(file)
      } catch (error) {
        // A person who has gone to another page no longer waits for this file.
        if (await isAbandoned()) return
        setRefusal(null)
        throw error
      }
      if (await isAbandoned()) return
      const refusedMeanwhile = refusalRef.current
      receive('file', file, found)
      // Files refused during the read had no other page to say so.
      setRefusal(refusedMeanwhile)
    })
    setFileRead(read)
  }

  const openFiles = (files: File[]) => {
    if (review.pending || question.current || files.length === 0) return
    const reason = refusalOf(files)
    if (reason !== null) {
      refuse(reason)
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
      setText(replaceNullCharacters(next))
      clearFileErrors()
    },
    readPaste: () => {
      if (text.trim() === '' || goForward(text)) return
      // Read before the question, so a text that is refused never costs the person their edits.
      let found: FoundData
      try {
        found = { kind: 'tunes', tunes: readList(text).tunes }
      } catch (error) {
        if (!(error instanceof ImportReadError)) throw error
        refuse(readErrorMessage(error))
        return
      }
      void replaceReview(() => receive('paste', text, found))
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
    editTune: (row) => move((current) => pageOpened(current, { name: 'edit', row })),
    openSetForAll: () => move((current) => pageOpened(current, { name: 'set_for_all' })),
    hasData,
    error: review.error ?? refusal?.reason ?? fileAction.error,
    refusalId: refusal?.id ?? 0,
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
