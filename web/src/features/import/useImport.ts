import { useEffect, useRef, useState } from 'react'
import { useConfirm } from '../../ui/Confirm'
import { useAction } from '../../ui/useAction'
import { useEndOnClose } from '../../ui/useEndOnClose'
import { useWindowFileDrop } from '../../ui/useFileDrop'
import { useLatest } from '../../ui/useLatest'
import { instrumentsFrom } from '../../domain/instruments'
import { holdMissingFileReload } from '../../platform/missingFileReload'
import { useOnline, useSyncEngine } from '../../sync/SyncProvider'
import { useAnalytics } from '../../usage/AnalyticsProvider'
import type { ImportEntry } from '../../usage/events'
import { DISCARD } from '../capture/recordCopy'
import { useSettingsRow } from '../settings/useSettingsRow'
import { DISCARD_IMPORT_MESSAGE, DISCARD_IMPORT_TITLE, PASTE_NOT_LOADED } from './importCopy'
import {
  currentPage,
  historyFrom,
  pageBack,
  pageChanged,
  pageForward,
  pageOpened,
  sourcePageOpened,
  START,
  type Basis,
  type ColumnChoices,
  type FoundData,
  type FoundTable,
  type ImportPage,
  type ImportSource,
  type SourcePageName,
} from './importPages'
import { ImportReadError } from './importReadError'
import { isPhoto, openImportFile, readErrorMessage, refusalOf } from './openImportFile'
import { readPastedText } from './readPastedText'
import { replaceNullCharacters } from './replaceNullCharacters'
import { useReview, type ReviewSession } from './review/useReview'
import { linksToLookUp, resolveLinks, type LookupProgress } from './sources/resolveLinks'
import { playlistServiceOf } from './sources/playlistLink'
import {
  changeColumnTarget,
  changeHeaderRow,
  chooseColumns,
  findHeaderRow,
  tunesFromTable,
} from './table/columns'
import { ReaderLoadError } from './table/loadReader'
import type { ColumnTarget } from './table/targets'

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
  /** Read the pasted text and go on. Returns the read, for the button that shows it. */
  readPaste: () => Promise<void> | undefined
  /** The link of the playlist page, also one that was pasted as a list. */
  playlistLink: string
  setPlaylistLink: (link: string) => void
  /** How far the lookup of links is, for the reading page. Null while there is none. */
  lookup: LookupProgress | null
  photos: readonly File[]
  /** Take files that were chosen or dropped, and open the page for their kind. */
  openFiles: (files: File[]) => void
  /** The read of the chosen file, for the button that shows it. Null once the person leaves. */
  fileRead: Promise<void> | null
  isDraggingFiles: boolean

  chooseTab: (index: number) => void
  /** Give a column of the shown table another target. */
  changeColumn: (column: number, target: ColumnTarget) => void
  setHasColumnNames: (hasColumnNames: boolean) => void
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
  const engine = useSyncEngine()
  const online = useOnline()
  const fileAction = useAction()
  const [closing, setClosing] = useState(false)
  const active = open && !closing
  const settings = useSettingsRow(active)

  const [openedFor, setOpenedFor] = useState(false)
  const [history, setHistory] = useState(START)
  const [text, setText] = useState('')
  const [playlistLink, setPlaylistLink] = useState('')
  const [lookup, setLookup] = useState<LookupProgress | null>(null)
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
    setPlaylistLink('')
    setFileRead(null)
    setLookup(null)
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

  // Counts the moves, so what is read after the person went elsewhere is ignored.
  const moves = useRef(0)
  /** Stops the lookup of links that runs now. */
  const lookupStop = useRef<AbortController | null>(null)
  const leavePage = () => {
    moves.current += 1
    lookupStop.current?.abort()
    lookupStop.current = null
  }
  useEffect(() => () => lookupStop.current?.abort(), [])

  // The closing sheet keeps its last content, so what the person gave can go now.
  useEndOnClose(closing, () => {
    leavePage()
    reset()
  })

  const move = (change: (current: typeof history) => typeof history) => {
    leavePage()
    setFileRead(null)
    setLookup(null)
    clearFileErrors()
    review.clearError()
    setHistory(change)
  }

  // Once for each table, so a later change in Settings never undoes the person's choices.
  if (page.name === 'columns' && page.choices === null && settings !== undefined) {
    const { rows, fromMarkdown } = page.table
    const played = instrumentsFrom(settings)
    const headerRow = findHeaderRow(rows, fromMarkdown)
    const choices = { columns: chooseColumns(rows, played, headerRow), headerRow, played }
    setHistory(pageChanged(history, { ...page, choices }))
  }
  const choices = page.name === 'columns' ? page.choices : null
  const canImportColumns =
    choices !== null &&
    choices.columns.some(({ target }) => target === 'title') &&
    !choices.columns.some(({ target }) => target === 'choose_instrument')

  const changeChoices = (change: (choices: ColumnChoices, table: FoundTable) => ColumnChoices) => {
    setHistory((current) => {
      const shown = currentPage(current)
      if (shown.name !== 'columns' || !shown.choices) return current
      return pageChanged(current, { ...shown, choices: change(shown.choices, shown.table) })
    })
  }

  const openColumns = (source: ImportSource, basis: Basis, table: FoundTable) => {
    move((current) => pageOpened(current, { name: 'columns', source, table, choices: null }, basis))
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
  const hasData = text.trim() !== '' || photos.length > 0 || playlistLink.trim() !== '' || hasFound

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
  /**
   * Make the test for a read that starts now: whether the person left it, after the answer when a
   * question is on screen.
   */
  const abandonedTest = () => {
    const started = moves.current
    return async () => ((await question.current) ?? false) || moves.current !== started
  }
  /** Take a step that opens a page, and keep the reason of files that were refused before it. */
  const keepRefusal = (step: () => void) => {
    const refused = refusalRef.current
    step()
    setRefusal(refused)
  }

  const lookUpLinks = async (
    source: ImportSource,
    basis: Basis,
    found: FoundData & { kind: 'tunes' },
  ) => {
    move((current) => pageOpened(current, { name: 'reading' }))
    const isAbandoned = abandonedTest()
    const stop = new AbortController()
    lookupStop.current = stop
    const tunes = await resolveLinks(found.tunes, engine.resolveLinks, {
      signal: stop.signal,
      onProgress: (progress) => {
        if (!stop.signal.aborted) setLookup(progress)
      },
    })
    if (await isAbandoned()) return
    keepRefusal(() => receive(source, basis, { ...found, tunes }))
  }

  /** Go on with what a text or a file held. Links with no title are looked up first. */
  const goOn = (source: ImportSource, basis: Basis, found: FoundData) => {
    if (found.kind === 'tunes' && online && linksToLookUp(found.tunes).length > 0) {
      void lookUpLinks(source, basis, found)
    } else receive(source, basis, found)
  }

  const readFile = (file: File) => {
    move(() => sourcePageOpened(START, 'file'))
    const isAbandoned = abandonedTest()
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
      // Files refused during the read had no other page to say so.
      keepRefusal(() => goOn('file', file, found))
    })
    setFileRead(read)
  }

  const textRef = useLatest(text)
  const readPaste = () => {
    if (text.trim() === '' || goForward(text)) return undefined
    if (playlistServiceOf(text)) {
      void replaceReview(() => {
        move((current) => pageOpened(current, { name: 'link' }, text))
        setPlaylistLink(text.trim())
      })
      return undefined
    }
    const isAbandoned = abandonedTest()
    setRefusal(null)
    return fileAction.attempt(async () => {
      let found: FoundData | null = null
      let failure: unknown = null
      try {
        found = await readPastedText(text)
      } catch (error) {
        failure = error
      }
      if ((await isAbandoned()) || textRef.current !== text) return
      // Read before the question, so a text that is refused never costs the person their edits.
      if (found) void replaceReview(() => goOn('paste', text, found))
      else throw pasteError(failure)
    })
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
    readPaste,
    playlistLink,
    setPlaylistLink,
    lookup,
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
    changeColumn: (column, target) =>
      changeChoices((current) => ({
        ...current,
        columns: changeColumnTarget(current.columns, column, target),
      })),
    setHasColumnNames: (hasColumnNames) =>
      changeChoices((current, { rows, fromMarkdown }) => ({
        ...current,
        headerRow: changeHeaderRow(rows, fromMarkdown, hasColumnNames),
      })),
    canImportColumns,
    importColumns: () => {
      if (page.name !== 'columns' || !choices || !canImportColumns || goForward(page)) return
      const { rows, date1904, otherTunes } = page.table
      const { columns, headerRow, played } = choices
      void replaceReview(() => {
        const tunes = tunesFromTable(rows, columns, headerRow, { played, date1904 })
        receive(page.source, page, { kind: 'tunes', tunes: [...tunes, ...otherTunes] })
      })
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

/** The error of a paste that was not read, with a message for the person when one is known. */
function pasteError(error: unknown): unknown {
  if (error instanceof ImportReadError) {
    return new Error(readErrorMessage(error, 'paste'), { cause: error })
  }
  return error instanceof ReaderLoadError ? new Error(PASTE_NOT_LOADED, { cause: error }) : error
}
