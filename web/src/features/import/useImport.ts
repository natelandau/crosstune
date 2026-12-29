import { useEffect, useRef, useState } from 'react'
import { useConfirm } from '../../ui/Confirm'
import { useAction } from '../../ui/useAction'
import { useEndOnClose } from '../../ui/useEndOnClose'
import { useWindowFileDrop } from '../../ui/useFileDrop'
import { useLatest } from '../../ui/useLatest'
import { instrumentsFrom } from '../../domain/instruments'
import { useBackGuard } from '../../layout/backGuard'
import { askBeforeLeaving } from '../../platform/askBeforeLeaving'
import { useFrame } from '../../platform/frame'
import { holdPageReload } from '../../platform/pageReload'
import type { ReadAllowance } from '../../api/types'
import { useOnline, useSyncEngine } from '../../sync/SyncProvider'
import { useAnalytics } from '../../usage/AnalyticsProvider'
import type { ImportEntry, ImportSource } from '../../usage/events'
import { DISCARD } from '../capture/recordCopy'
import { allowPopups, unavailableNow } from '../links/findRecordingsCopy'
import { unreadableFilesMessage } from '../scans/scanCopy'
import { useSettingsRow } from '../settings/useSettingsRow'
import { areSameChoices, firstChoices, leftInColumns, reviewOfColumns } from './columnChoices'
import type { FoundTune } from './foundTune'
import {
  DISCARD_IMPORT_MESSAGE,
  DISCARD_IMPORT_TITLE,
  GOOGLE_SHEETS,
  IMPORT_OFFLINE,
  NO_TUNES_IN_FILE,
  NO_TUNES_IN_SHEET,
  NOT_A_PLAYLIST_LINK,
  PASTE_NOT_LOADED,
  PHOTOS_AND_PLAYLISTS_UNAVAILABLE,
  photosLeftOutText,
  PLAYLIST_FAILED,
  PLAYLISTS_UNAVAILABLE,
  PLAYLIST_NOT_OPEN,
  SERVICE_TOO_SLOW,
  SHEET_ACCESS_REFUSED,
  SHEET_TOO_LARGE,
} from './importCopy'
import type { SheetFailure } from './google/googleSheets'
import { useGoogleSheets, type GoogleSheets } from './google/useGoogleSheets'
import {
  currentPage,
  historyFrom,
  lastPageChanged,
  pageBack,
  pageChanged,
  pageForward,
  pageOpened,
  passingPageLeft,
  passingPageOpened,
  reviewAhead,
  reviewLeftOut,
  reviewReplaced,
  sourcePageOpened,
  START,
  textFileReturned,
  unansweredReviewOpened,
  type Basis,
  type ColumnChoices,
  type ColumnsPageData,
  type FoundData,
  type FoundTable,
  type FoundTunes,
  type ImportPage,
  type PageHistory,
  type SourcePageName,
  type TextForAI,
} from './importPages'
import { ImportReadError } from './importReadError'
import {
  failureOfAI,
  failureOfBlock,
  failureOfDeviceRead,
  failureOfPlaylist,
  failureOfSheet,
} from './importReport'
import { isPhoto, openImportFile, readErrorMessage, refusalOf } from './openImportFile'
import { readPastedText } from './readPastedText'
import {
  canTryAIAgain,
  isReadWithoutAI,
  type AITextOutcome,
  type NotSentReason,
} from './readWithoutAI'
import { replaceUnstorableCharacters } from './replaceUnstorableCharacters'
import { useReview, type ReviewOrigin, type ReviewSession } from './review/useReview'
import type { AIQuestion } from './sources/aiAnswers'
import { photosBlockText } from './sources/photosBlockText'
import { gaveTunes, isRead, photoSteps, type PhotoSteps } from './sources/photoSteps'
import { isSpotifyLink, playlistServiceOf } from './sources/playlistLink'
import { readPlaylist, type PlaylistRead } from './sources/readPlaylist'
import { foundOnPage, type AIReadResult } from './sources/readWithAI'
import {
  linksToLookUp,
  nameByLinks,
  resolveLinks,
  type AnsweredLinks,
  type LookupProgress,
} from './sources/resolveLinks'
import { useAIPermission } from './sources/useAIPermission'
import {
  freeReadsLeft,
  photoPagesLeft,
  useAllowance,
  type Allowance,
  type ReadingBlock,
} from './sources/useAllowance'
import {
  readingPlace,
  usePageReads,
  type PageResults,
  type ReadCallbacks,
} from './sources/usePageReads'
import { MOST_PAGES, usePhotoPages, type PhotoPage } from './sources/usePhotoPages'
import { useTextRead } from './sources/useTextRead'
import { changeColumnTarget, changeHeaderRow } from './table/columns'
import { ReaderLoadError } from './table/loadReader'
import { preloadReaders } from './table/preloadReaders'
import type { ColumnTarget } from './table/targets'
import type { Workbook } from './table/workbook'
import { textKey } from './textKey'
import { useImportReports } from './useImportReports'

/** The photo pages of an import, and the AI reads of them. */
export interface PhotoSession
  extends
    Pick<PhotoSteps, 'uses' | 'room' | 'canRemove' | 'canRetry'>,
    Pick<Allowance, 'awaitsFreeLimit'> {
  pages: readonly PhotoPage[]
  results: PageResults
  /** The place of the page that is being read, or null while nothing is read. */
  placeRead: number | null
  allowance: ReadAllowance | null
  /** Why no photo can be read now, or null. */
  block: ReadingBlock | null
  canContinue: boolean
  remove: (page: PhotoPage) => void
  /** Read the pages, or go to the review of those that were read when none can be read. */
  read: () => Promise<void> | undefined
  /** Read one page again, after a question when its tunes would replace edits. */
  retry: (page: PhotoPage) => void
  /** True when the reads have ended and at least one tune was found. */
  canReview: boolean
  /** Go to the review with the pages that were read. */
  review: () => void
}

/** The link of the playlist page, and the read of its playlist. */
export interface PlaylistSession {
  /** Also one that was pasted as a list. */
  link: string
  setLink: (link: string) => void
  /** True for a link to Spotify, whose playlists cannot be read yet. */
  isSpotify: boolean
  canRead: boolean
  /** Read the playlist, or go to the review that this link gave before. */
  read: () => void
  /** How many tunes the read has given so far. */
  count: number
  /** What a read that stopped in the middle gave, or null. */
  part: PlaylistRead | null
  /** Go on from where the read stopped. */
  readOn: () => void
  /** Go to the review with the part. */
  takePart: () => void
}

/** The choice of a sheet in Google's own windows, and the read of it. */
export interface SheetsSession extends Pick<GoogleSheets, 'load' | 'read' | 'isAway' | 'onHidden'> {
  /** False until Google's window can open within the click. */
  canChoose: boolean
  /** Why no sheet can be chosen now, or null. */
  problem: 'offline' | 'not_loaded' | null
  /** Open Google's window, then go on with the sheet that the person chooses. */
  choose: () => void
}

export interface ImportSession {
  page: ImportPage
  canGoBack: boolean
  back: () => void
  /** Open the page of a source, with what the person did there before. */
  openSource: (name: SourcePageName) => void

  /**
   * Take what a source found and go on: tunes to the review, a table to its columns, a workbook
   * to its tabs. `basis` is what the data was read from. The same basis leads to the page ahead.
   */
  receive: (source: ImportSource, basis: Basis, found: FoundData) => void
  /**
   * Go to the page that Back left, with its edits. A list that AI gave no answer for goes to AI
   * again first.
   */
  goForward: () => Promise<void> | undefined
  canGoForward: boolean

  text: string
  setText: (text: string) => void
  /** Read the pasted text and go on. Returns the read, for the button that shows it. */
  readPaste: () => Promise<void> | undefined
  playlist: PlaylistSession
  sheets: SheetsSession
  /** How far the lookup of links is, for the reading page. Null while there is none. */
  lookup: LookupProgress | null
  photos: PhotoSession
  /** Answer the question of the permission page. A no sends nothing. */
  allowAI: () => Promise<void> | undefined
  refuseAI: () => void
  /** Leave for the plan's sheet, after a question when there is something to lose. */
  getPremium: () => void
  /** True once the person chose Get Premium, for the sheet's end. */
  wantsPremium: boolean
  /** Take files that were chosen or dropped, and open the page for their kind. */
  openFiles: (files: File[]) => void
  /** The read of the chosen file, for the button that shows it. Null once the person leaves. */
  fileRead: Promise<void> | null
  isDraggingFiles: boolean

  chooseTab: (index: number) => void
  /**
   * Give a column of the shown table another target. On the review, this reads the tunes again,
   * after a question when the person worked on them.
   */
  changeColumn: (column: number, target: ColumnTarget) => void
  setHasColumnNames: (hasColumnNames: boolean) => void
  canImportColumns: boolean
  importColumns: () => void

  review: ReviewSession
  /** What the review waits for, with the choices of its columns. */
  leftToChoose: number
  canAdd: boolean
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

/** The columns that a page shows, on their own page or over the tunes of the review. */
function columnsOf(page: ImportPage): ColumnsPageData | null {
  if (page.name === 'columns') return page
  return page.name === 'review' ? page.columns : null
}

/** Whether the person imports columns of a table in another way than was found for them. */
function hasChosenColumns({ visits }: PageHistory): boolean {
  return visits.some(({ page }) => {
    const shown = columnsOf(page)
    return (
      shown?.choices != null &&
      !areSameChoices(shown.choices, firstChoices(shown.table, shown.choices.played))
    )
  })
}

function leftInReviewColumns(page: ImportPage): number {
  const choices = page.name === 'review' ? page.columns?.choices : null
  return choices ? leftInColumns(choices) : 0
}

const SHEET_FAILURE_TEXTS: Readonly<Record<SheetFailure, string>> = {
  refused: SHEET_ACCESS_REFUSED,
  blocked: allowPopups('Google'),
  too_large: SHEET_TOO_LARGE,
  no_tunes: NO_TUNES_IN_SHEET,
  unavailable: unavailableNow(GOOGLE_SHEETS),
}

/** The longest text that the API reads with AI. */
const MAX_AI_TEXT_BYTES = 50_000

const SOURCE_OF_PAGE: Readonly<Record<SourcePageName, ImportSource>> = {
  photos: 'photo',
  paste: 'paste',
  link: 'playlist',
  sheets: 'google_sheets',
  file: 'file',
}

/** What a press that waits for the answers of other devices leads to. */
type PermissionCheck =
  | { what: 'photos_page' | 'text' }
  /** The place of the page that is read first. */
  | { what: 'photos'; place: number }

const READING_LIST_PAGE: ImportPage = { name: 'reading', what: 'text' }
/** The pages that show such a wait. Not in the history, so Back leads to where the press was. */
const CHECK_PAGES: Readonly<Record<PermissionCheck['what'], ImportPage>> = {
  photos_page: READING_LIST_PAGE,
  text: READING_LIST_PAGE,
  photos: { name: 'reading', what: 'photos' },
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
  const { attempt: attemptFileAction } = fileAction
  const [closing, setClosing] = useState(false)
  const active = open && !closing
  const settings = useSettingsRow(active)
  const permission = useAIPermission()
  const permissionRef = useLatest(permission)
  /** What a press waits for while the answers of other devices are fetched, or null. */
  const [check, setCheck] = useState<PermissionCheck | null>(null)
  const isLarge = useFrame() !== 'phone'

  const [openedFor, setOpenedFor] = useState(false)
  const [history, setHistory] = useState(START)
  const [text, setText] = useState('')
  const [playlistLink, setPlaylistLink] = useState('')
  const [playlistCount, setPlaylistCount] = useState(0)
  const [playlistPart, setPlaylistPart] = useState<PlaylistRead | null>(null)
  const [lookup, setLookup] = useState<LookupProgress | null>(null)
  const allowance = useAllowance(active)
  const photosBlockRef = useLatest(allowance.photosBlock)
  const [wantsPremium, setWantsPremium] = useState(false)
  // Why the last files or text were refused. Apart from the read's error, which a new read clears.
  const [refusal, setRefusal] = useState<Refusal | null>(null)
  const refusals = useRef(0)
  const refuse = (reason: string, { keepsOther = false } = {}) => {
    refusals.current += 1
    const next = { reason, id: refusals.current }
    setRefusal((current) => (keepsOther ? (current ?? next) : next))
  }
  const {
    beginImport,
    reportSource,
    reportFailure,
    reportListFailure,
    newPhotoRead,
    reportPhotoFailure,
  } = useImportReports()
  /** Whether the person is still at the photos that they gave last. */
  const isAtPhotos = useRef(false)
  const photoPages = usePhotoPages((names) => {
    refuse(unreadableFilesMessage(names))
    if (isAtPhotos.current) reportFailure('photo', 'unreadable_file')
  })
  /** The answers that the last review of the photos was made of. */
  const photoAnswers = useRef<readonly AIReadResult[]>([])
  /** Give the same object for the photos until one more page gives tunes. */
  const readKeyOfPhotos = (answers: readonly AIReadResult[]) => {
    const last = photoAnswers.current
    const isSame = answers.length === last.length && answers.every((one) => last.includes(one))
    if (!isSame) photoAnswers.current = answers
    return photoAnswers.current
  }
  const pageReads = usePageReads()
  const { stop: stopPageReads } = pageReads
  /** The pages whose tunes the last review of the photos was made with. */
  const [reviewedPages, setReviewedPages] = useState<ReadonlySet<number>>(new Set())
  const textRead = useTextRead()
  const { stop: stopTextRead } = textRead
  const [fileRead, setFileRead] = useState<Promise<void> | null>(null)
  const page = currentPage(history)
  const pageRef = useLatest(page)
  const googleSheets = useGoogleSheets(active && page.name === 'sheets')
  const onlineRef = useLatest(online)

  const clearFileErrors = () => {
    setRefusal(null)
    fileAction.clear()
  }
  const clearPhotos = () => {
    photoPages.clear()
    pageReads.clear()
  }
  /** Remove the photos that were read, but not one whose tunes came after the review was made. */
  const clearReviewedPhotos = () => {
    const { results } = pageReads
    for (const photo of photoPages.pages) {
      const isMissing = gaveTunes(results)(photo) && !reviewedPages.has(photo.id)
      if (isRead(results)(photo) && !isMissing) photoPages.remove(photo.id)
    }
  }
  const clearDrafts = () => {
    setText('')
    clearPhotos()
    setPlaylistLink('')
    setPlaylistPart(null)
    setFileRead(null)
    setLookup(null)
    clearFileErrors()
  }
  const isReviewSettled = page.name === 'review' && leftInReviewColumns(page) === 0
  const review = useReview(active, isReviewSettled, ({ added, merged }) => {
    // Only what was added: a list given to another source is still to import.
    if (page.name === 'review' && page.source === 'paste') setText('')
    if (page.name === 'review' && page.source === 'photo') clearReviewedPhotos()
    if (page.name === 'review' && page.source === 'playlist') {
      // The link can have come from the paste page, which still holds it.
      if (text.trim() === playlistLink.trim()) setText('')
      setPlaylistLink('')
    }
    clearFileErrors()
    // What the person chooses next begins another import.
    beginImport()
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
      setWantsPremium(false)
      reset()
    }
  }

  // Reported once per opening.
  const reported = useRef(false)
  useEffect(() => {
    if (!open) reported.current = false
    else if (!reported.current) {
      reported.current = true
      beginImport()
      void attemptFileAction(() => permissionRef.current.startImport())
      // So the answers of other devices are here before the first press that needs them.
      void engine.sync()
      void preloadReaders()
      analytics.send('import_started', { entry })
    }
  }, [open, entry, analytics, beginImport, engine, attemptFileAction, permissionRef])

  // A reload would lose the import. The page says itself that a reader did not load. Held until the
  // closed sheet is taken away, which is the step that opens the Plan sheet after Get Premium.
  useEffect(() => (open ? holdPageReload() : undefined), [open])

  // Counts the moves, so what is read after the person went elsewhere is ignored.
  const moves = useRef(0)
  /** Stops the lookup of links, or the read of a file, a playlist, or a sheet, that runs now. */
  const requestStop = useRef<AbortController | null>(null)
  // Kept for the whole import, so going back and on again asks for no link twice.
  const answeredLinks = useRef<AnsweredLinks>(new Map())
  /** Make the signal for a request that starts now, which leaving its page aborts. */
  const startRequest = () => {
    const stop = new AbortController()
    requestStop.current = stop
    return stop.signal
  }
  const leavePage = () => {
    moves.current += 1
    requestStop.current?.abort()
    requestStop.current = null
    setCheck(null)
    pageReads.leave()
  }
  /**
   * Whether AI may read what the question is about, once the answers of other devices are here.
   * The import shows `shown` until then.
   */
  const isAllowedNow = async (question: AIQuestion, shown: PermissionCheck) => {
    const started = moves.current
    setCheck(shown)
    try {
      return await permission.isAllowedNow(question)
    } finally {
      // A later press can have begun a check of its own.
      if (moves.current === started) setCheck(null)
    }
  }
  useEffect(
    () => () => {
      moves.current += 1
      requestStop.current?.abort()
      stopPageReads()
      stopTextRead()
    },
    [stopPageReads, stopTextRead],
  )

  // The closing sheet keeps its last content, so what the person gave can go now.
  useEndOnClose(closing, () => {
    leavePage()
    stopPageReads()
    stopTextRead()
    answeredLinks.current = new Map()
    reset()
  })

  const move = (
    change: (current: typeof history) => typeof history,
    { keepsRefusal = false } = {},
  ) => {
    leavePage()
    setFileRead(null)
    setLookup(null)
    setPlaylistPart(null)
    if (keepsRefusal) fileAction.clear()
    else clearFileErrors()
    review.clearError()
    setHistory(change)
  }

  /** Start the review of the tunes that the columns give, and return the page that shows it. */
  const startTableReview = (columnsPage: ColumnsPageData, choices: ColumnChoices) => {
    const { tunes, unreadCount, page } = reviewOfColumns(columnsPage, choices)
    review.start(tunes, originOfColumns(columnsPage), { unreadCount })
    return page
  }

  if (page.name === 'columns' && page.choices === null && settings !== undefined) {
    // Once for each table, so a later change in Settings never undoes the person's choices.
    const choices = firstChoices(page.table, instrumentsFrom(settings))
    setHistory(pageChanged(history, { ...page, choices }))
  } else if (page.name === 'columns' && page.choices && isLarge) {
    // A large screen has the columns on the review. One with edits that was made with other
    // columns stays, and Continue asks before it is replaced.
    const ahead = pageForward(history, page)
    if (ahead) setHistory(ahead)
    else if (!reviewAhead(history) || !review.isEdited) {
      setHistory(pageOpened(history, startTableReview(page, page.choices), page))
    }
  } else if (page.name === 'review' && !isLarge && leftInReviewColumns(page) > 0) {
    // On a phone only the columns page can give the answers that are missing.
    setHistory(pageBack(history))
  }
  const choices = page.name === 'columns' ? page.choices : null
  const canImportColumns = choices !== null && leftInColumns(choices) === 0

  const changeChoices = (change: (choices: ColumnChoices, table: FoundTable) => ColumnChoices) => {
    const shown = columnsOf(page)
    if (!shown?.choices || review.pending) return
    const choices = change(shown.choices, shown.table)
    if (areSameChoices(choices, shown.choices)) return
    if (page.name === 'columns') {
      // The columns that the review ahead was made with, when the person chose them again.
      const made = reviewAhead(history)?.columns
      const isMade = made?.table === shown.table && made.choices
      const again = isMade && areSameChoices(isMade, choices) ? made : null
      setHistory((current) => pageChanged(current, again ?? { ...shown, choices }))
      return
    }
    void replaceReview(() => {
      // A window made small during the question can show the columns page in place of the review.
      if (pageRef.current.name === 'columns') {
        setHistory((current) => lastPageChanged(current, { ...shown, choices }))
        return
      }
      const reviewPage = startTableReview({ ...shown, choices }, choices)
      setHistory((current) => reviewReplaced(current, reviewPage))
    })
  }

  const openColumns = (source: ImportSource, basis: Basis, table: FoundTable) => {
    move((current) => pageOpened(current, { name: 'columns', source, table, choices: null }, basis))
  }

  const receive = (source: ImportSource, basis: Basis, found: FoundData) => {
    if (found.kind === 'tunes') {
      const { tunes, reader, readKey = tunes, playlistService, listName, unreadCount } = found
      const { isReadWithoutAI, unansweredList } = found
      review.start(tunes, { source, reader, readKey }, { listName, unreadCount })
      const opened = {
        name: 'review',
        source,
        columns: null,
        tableRows: [],
        playlistService,
      } as const
      move((current) => pageOpened(current, { ...opened, isReadWithoutAI, unansweredList }, basis))
      return
    }
    if (found.kind === 'table') {
      openColumns(source, basis, found.table)
      return
    }
    const { workbook, title } = found
    const [only, second] = workbook.tabs
    if (only && !second) openColumns(source, basis, tableOfTab(only, workbook))
    else move((current) => pageOpened(current, { name: 'tab', source, workbook, title }, basis))
  }

  /** Go to the page ahead, when it was made from `basis`. Ask before reading the same data again. */
  const goForward = (basis?: Basis) => {
    const next = pageForward(history, basis)
    if (!next) return false
    const ahead = currentPage(next)
    // The links of a table are never looked up.
    if (ahead.name === 'review' && !ahead.columns) openReviewAhead(() => next)
    else move(() => next)
    return true
  }

  const back = () => {
    if (review.pending || googleSheets.isAwayNow()) return
    if (check && page.name !== 'reading') {
      // The page that the press was on is still there.
      isAtPhotos.current = page.name === 'photos'
      move((current) => current)
      return
    }
    isAtPhotos.current = false
    const isPhotoReview = page.name === 'review' && page.source === 'photo'
    const hasPageToRead = !photoPages.pages.every(isRead(pageReads.results))
    move((current) => {
      const before = pageBack(current)
      // The page of the reads is the one that offers to read a photo again.
      if (isPhotoReview && hasPageToRead) {
        return passingPageOpened(before, { name: 'reading', what: 'photos' })
      }
      // A large screen shows the columns on the review, so Back leads to where they came from.
      return isLarge && currentPage(before).name === 'columns' ? pageBack(before) : before
    })
  }

  const hasFound = history.visits.some((visit) => HOLDS_FOUND.has(visit.page.name))
  // A list from a file is only here until it is read. Its read can be paid for already.
  const hasList =
    page.name === 'reading' ||
    (page.name === 'permission' && page.kind === 'text') ||
    check?.what === 'text'
  const hasSourceData =
    text.trim() !== '' ||
    photoPages.pages.length > 0 ||
    playlistLink.trim() !== '' ||
    hasFound ||
    hasList
  // On the last page the import is done, so what is left in a source goes with no question.
  const hasData = page.name !== 'done' && hasSourceData
  const asksBeforeLeaving = active && hasData
  useEffect(() => (asksBeforeLeaving ? askBeforeLeaving() : undefined), [asksBeforeLeaving])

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
  /** Whether the review and the columns can go, after a question when the person worked on them. */
  const canReplaceColumns = async () =>
    !(review.isEdited || hasChosenColumns(history)) || (await askDiscard())
  /** Run a step that also gives up the columns, after a question when the person chose any. */
  const replaceColumns = async (step: () => void) => {
    if (!(await canReplaceColumns())) return
    if (review.isEdited) {
      review.reset()
      setHistory(reviewLeftOut)
    }
    step()
  }

  const refusalRef = useLatest(refusal)
  const textRef = useLatest(text)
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
    // A step can refuse something itself, and that is the news.
    setRefusal((current) => current ?? refused)
  }

  /**
   * Look up the links of tunes with no title, then take `step` with the tunes as they are named.
   * `openPage` opens the page that shows the lookup.
   */
  const lookUpLinks = async (
    tunes: readonly FoundTune[],
    openPage: typeof pageOpened,
    step: (tunes: FoundTune[]) => void,
  ) => {
    move((current) => openPage(current, { name: 'reading', what: 'links' }))
    const isAbandoned = abandonedTest()
    const signal = startRequest()
    const named = await resolveLinks(tunes, engine.resolveLinks, {
      signal,
      answered: answeredLinks.current,
      onProgress: (progress) => {
        if (!signal.aborted) setLookup(progress)
      },
    })
    if (await isAbandoned()) return
    keepRefusal(() => step(named))
  }

  /**
   * Go to the review ahead with `change`. Links that could not be looked up before, such as
   * offline, are looked up first. The review keeps its edits.
   */
  const openReviewAhead = (change: (current: PageHistory) => PageHistory) => {
    const tunes = review.rows.map(({ tune }) => tune)
    if (!onlineRef.current || linksToLookUp(tunes, answeredLinks.current).length === 0) {
      // A lookup that the person left can have got some answers.
      review.nameUntitledTunes(nameByLinks(tunes, answeredLinks.current))
      move(change)
      return
    }
    void lookUpLinks(tunes, passingPageOpened, (named) => {
      review.nameUntitledTunes(named)
      move(change)
    })
  }

  /** Go on with what a text or a file held. Links with no title are looked up first. */
  const goOn = (source: ImportSource, basis: Basis, found: FoundData) => {
    if (source === 'file' && found.kind === 'tunes' && found.tunes.length === 0) {
      move(passingPageLeft)
      refuse(NO_TUNES_IN_FILE)
      return
    }
    if (found.kind !== 'tunes') {
      receive(source, basis, found)
      return
    }
    const receiveNamed = (tunes: FoundTune[]) => receive(source, basis, { ...found, tunes })
    if (online && linksToLookUp(found.tunes, answeredLinks.current).length > 0) {
      void lookUpLinks(found.tunes, pageOpened, receiveNamed)
    } else receiveNamed(nameByLinks(found.tunes, answeredLinks.current))
  }

  /** Open a page that leads on to the read of a list. */
  const openBeforeRead = ({ isTriedAgain }: TextForAI, opened: ImportPage) =>
    move((current) => (isTriedAgain ? passingPageOpened : pageOpened)(current, opened))

  /** Go on with a list that AI gave no tunes for. */
  const goOnByRules = (
    list: TextForAI,
    outcome: AITextOutcome,
    { isTurnedOff }: { isTurnedOff: boolean },
  ) => {
    const hasTunes = list.found.tunes.length > 0
    reportListFailure(outcome, { source: list.source, hasTunes, isTurnedOff })
    const found = foundByRules(list, outcome, isTurnedOff)
    if (list.isTriedAgain) openReviewAhead((current) => unansweredReviewOpened(current, found))
    else goOn(list.source, list.basis, found)
  }

  /** Read a list in text with AI, which the person allowed. */
  const readTextWithAI = async (list: TextForAI) => {
    const { source, basis, text } = list
    openBeforeRead(list, { name: 'reading', what: 'text' })
    const isAbandoned = abandonedTest()
    const result = await textRead.read(text, {
      isAllowed: () => permission.isAllowed('text'),
      onSend: () => allowance.startRead('text'),
      onIdle: allowance.refresh,
    })
    const isTurnedOff = await permission.isTurnedOff()
    if (await isAbandoned()) return
    if (result.kind === 'not_allowed') {
      openBeforeRead(list, { name: 'permission', kind: 'text', list })
      return
    }
    if (result.kind !== 'ok' || result.tunes.length === 0) {
      goOnByRules(list, result, { isTurnedOff })
      return
    }
    const tunes = result.tunes.map((tune) => foundOnPage(tune, null))
    // Edits can still be there, as the new try began with them in place.
    if (list.isTriedAgain) review.reset()
    goOn(source, basis, { kind: 'tunes', tunes, reader: 'ai', readKey: basis })
  }

  /** How a list in text is read further: by AI, after a question or not, or why it is not. */
  const readerOf = async (text: string | undefined): Promise<TextReader> => {
    if (text === undefined) return 'not_needed'
    // Before the limits, as this read can have been the last free one.
    if (textRead.hasRead(text)) return 'ai'
    // A read of an older press that waits for a busy server must not go out on an answer that this
    // press finds to be old. A free read that the person said yes to needs no new question.
    const wasWaiting = textRead.isWaiting(text)
    textRead.refuse(text)
    // As it is now: a question can have been open since the person pressed Continue.
    if (!onlineRef.current) return 'offline'
    if (new TextEncoder().encode(text).length > MAX_AI_TEXT_BYTES) return 'too_long'
    const known = await allowance.latest()
    if (!known) return 'reads_unknown'
    const freeReads = freeReadsLeft(known)
    // A limit of zero is how reading is turned off for everyone.
    if (freeReads === 0) return known.limit === 0 ? 'reading_off' : 'no_reads_left'
    // Each free read is one of a few, so the person decides about every list. A yes to another list
    // does not take back their no to this one.
    if (permission.isKeptFromAI(text) || (freeReads !== null && !wasWaiting)) return 'question'
    return (await isAllowedNow({ kind: 'text', text }, { what: 'text' })) ? 'ai' : 'question'
  }

  /**
   * Decide how a list is read, or give null once the person left. Ask after any question, and
   * right before the read: while a question is open, a read under way can fail, and the list
   * would then be sent with no yes.
   */
  const decideReader = async (
    text: string | undefined,
    isAbandoned: () => Promise<boolean>,
  ): Promise<ReaderDecision | null> => {
    const isTurnedOff = await permission.isTurnedOff()
    const reader = await readerOf(text)
    const wasAsked = question.current !== null
    if (await isAbandoned()) return null
    return wasAsked ? decideReader(text, isAbandoned) : { reader, isTurnedOff }
  }

  /** Go on with what a pasted text or a file held. */
  const goOnWith = (
    decision: ReaderDecision,
    source: ImportSource,
    basis: Basis,
    found: FoundData,
  ) => {
    const text = textForAIOf(found)
    if (found.kind !== 'tunes' || text === undefined) {
      goOn(source, basis, found)
      return
    }
    readList({ source, basis: textKey(text), text, found }, decision)
  }

  const readList = (list: TextForAI, { reader, isTurnedOff }: ReaderDecision) => {
    if (reader === 'ai') void readTextWithAI(list)
    else if (reader === 'question') {
      openBeforeRead(list, { name: 'permission', kind: 'text', list })
    } else goOnByRules(list, reader, { isTurnedOff })
  }

  /**
   * Send the list of the review ahead to AI again. The review stays ahead, with its edits, until
   * AI gives tunes. `onKept` runs when the person keeps the edits.
   */
  const readListAgain = async (unanswered: TextForAI, onKept?: () => void) => {
    const list = { ...unanswered, isTriedAgain: true }
    const isAbandoned = abandonedTest()
    const hasChanged = () => list.source === 'paste' && textKey(textRef.current) !== list.basis
    let decision = await decideReader(list.text, isAbandoned)
    if (!decision || hasChanged()) return
    const isSent = decision.reader === 'ai' || decision.reader === 'question'
    if (isSent && review.isEdited) {
      if (!(await askDiscard())) {
        onKept?.()
        return
      }
      decision = await decideReader(list.text, isAbandoned)
      if (!decision || hasChanged()) return
    }
    const decided = decision
    keepRefusal(() => readList(list, decided))
  }

  /**
   * Go on to the page ahead made from `basis`, or return null when there is none. `text` is the
   * list as the person gives it now, which can differ from the one before in its white space.
   */
  const goOnAhead = (basis?: Basis, text?: string) => {
    const unanswered = pageForward(history, basis) && reviewAhead(history)?.unansweredList
    if (!unanswered) return goForward(basis) ? undefined : null
    setRefusal(null)
    const list = { ...unanswered, text: text ?? unanswered.text }
    return fileAction.attempt(() => readListAgain(list))
  }

  const { pages: photos } = photoPages
  const { results } = pageReads
  const placeRead = pageReads.isReading ? readingPlace(photos, pageReads) : null
  // The question about photos stands before their page, so the review is one page further on.
  const isPhotoQuestion = page.name === 'permission' && page.kind === 'photos'
  const ahead = reviewAhead(isPhotoQuestion ? sourcePageOpened(history, 'photos') : history)
  const steps = photoSteps({
    pages: photos,
    results,
    underWay: pageReads.underWay,
    allowance: allowance.allowance,
    block: allowance.photosBlock,
    online,
    reviewedPages: ahead?.source === 'photo' ? reviewedPages : null,
  })

  /** Ask about photos, before the page for them. What the import holds stays ahead. */
  const askForPhotos = (options?: { keepsRefusal: boolean }) => {
    // A photo that waits for a busy server must not go out behind the question.
    pageReads.refuse()
    move(
      (current) =>
        passingPageOpened(
          { ...passingPageLeft(current), at: 0 },
          { name: 'permission', kind: 'photos' },
        ),
      options,
    )
  }

  /**
   * Open the photos page, after the question about AI when the answer is not a yes. Tunes that were
   * read are there to see without one. `notice` says there why some photos were left out.
   */
  const openPhotos = async (
    from: (current: PageHistory) => PageHistory,
    notice: string | null = null,
  ) => {
    clearFileErrors()
    const isAbandoned = abandonedTest()
    const isOpen =
      steps.hasReadTunes || (await isAllowedNow({ kind: 'photos' }, { what: 'photos_page' }))
    if (await isAbandoned()) return
    // A photo given with this press can have been refused during the wait.
    const options = { keepsRefusal: true }
    if (isOpen) move((current) => sourcePageOpened(from(current), 'photos'), options)
    else askForPhotos(options)
    if (notice !== null) refuse(notice, { keepsOther: true })
  }

  /** Go to the review with the tunes of the pages that were read, in the order of the pages. */
  const reviewPhotos = (results: PageResults) => {
    const tunes = photos.flatMap(({ id }) => {
      const result = results.get(id)
      return result?.kind === 'ok' ? result.tunes.map((tune) => foundOnPage(tune, id)) : []
    })
    // Edits can still be there, as the read that replaces them began with them in place.
    if (review.isEdited) review.reset()
    const reviewed = photos.filter(gaveTunes(results)).map(({ id }) => id)
    setReviewedPages(new Set(reviewed))
    const readKey = readKeyOfPhotos(reviewed.flatMap((id) => results.get(id) ?? []))
    goOn('photo', photos, { kind: 'tunes', tunes, reader: 'ai', readKey })
  }

  /** Return to the review of these photos, with its edits, unless a page gave tunes since. */
  const returnToReview = () => {
    if (!steps.canReturnToReview) return false
    openReviewAhead((current) => pageForward(passingPageLeft(current)) ?? current)
    return true
  }

  /** Open the page of the reads. The review ahead stays until a page gives tunes to replace it. */
  const showPhotoReads = () =>
    move((current) => passingPageOpened(current, { name: 'reading', what: 'photos' }))

  /** Read photos. `again` is one that the person asked for, also when AI answered it before. */
  const startPhotoReads = (pages: readonly PhotoPage[], again?: PhotoPage) => {
    showPhotoReads()
    const isLeft = abandonedTest()
    const callbacks: ReadCallbacks = {
      isAllowed: () => permission.isAllowed('photos'),
      onSend: () => allowance.startRead('photos'),
      onPageEnd: (page, result) => reportPhotoFailure(page, failureOfAI(result)),
      onIdle: allowance.refresh,
      onNotAllowed: (results) => {
        // Tunes that were read stay on screen. Try Again asks for the pages that were not sent.
        if (photos.some(gaveTunes(results))) return
        void isLeft().then((left) => {
          if (!left) askForPhotos()
        })
      },
      onSettled: (results) => {
        // A page with nothing to show for it stays on screen, to say so.
        if (!photos.every(gaveTunes(results))) return
        void isLeft().then((left) => {
          if (!left) reviewPhotos(results)
        })
      },
    }
    newPhotoRead(pages)
    pageReads.start(pages, callbacks, again)
  }

  const reviewReadPhotos = () => {
    if (returnToReview()) return
    // A page that was still read after the person left can have given tunes since.
    if (pageReads.hasRun()) reviewPhotos(results)
    else void replaceReview(() => reviewPhotos(results))
  }

  const readPhotos = () => {
    if (steps.next === 'review') reviewReadPhotos()
    if (steps.next === 'show_reads') showPhotoReads()
    if (steps.next === 'say_offline') {
      refuse(IMPORT_OFFLINE)
      reportFailure('photo', 'offline')
    }
    if (steps.next !== 'send') return undefined
    // A photo of an older press must not go out while this one waits for the answers of others.
    pageReads.refuse()
    const isAbandoned = abandonedTest()
    return fileAction.attempt(async () => {
      const place = readingPlace(photos, pageReads) ?? 0
      const allowed = await isAllowedNow({ kind: 'photos' }, { what: 'photos', place })
      if (await isAbandoned()) return
      if (!allowed) {
        askForPhotos()
        return
      }
      if (!review.isEdited || (await askDiscard())) startPhotoReads(photos)
    })
  }

  const readPhotoAgain = async (photo: PhotoPage) => {
    // Try Again stays on screen during the check of the first press.
    if (check) return
    // The person who still waits for the other reads keeps them.
    if (!pageReads.hasRun()) pageReads.refuse()
    const isAbandoned = abandonedTest()
    const place = photos.indexOf(photo)
    const allowed = await isAllowedNow({ kind: 'photos' }, { what: 'photos', place })
    if (await isAbandoned()) return
    if (!allowed) {
      askForPhotos()
      return
    }
    // The person who still waits for these reads agreed to them.
    if (pageReads.hasRun()) {
      newPhotoRead([photo])
      pageReads.retry(photo)
    } else if (!review.isEdited || (await askDiscard())) startPhotoReads([photo], photo)
  }

  /** Read a file. With the review of a text file at hand, ask about its edits once it is needed. */
  const readFile = (file: File) => {
    reportSource('file')
    isAtPhotos.current = false
    const returned = textFileReturned(history)
    const returnToStart = () => move(() => passingPageLeft(history))
    move(() => returned ?? sourcePageOpened(START, 'file'))
    const isAbandoned = abandonedTest()
    const signal = startRequest()
    const read = fileAction.attempt(async () => {
      let found: FoundData
      try {
        found = await openImportFile(file, signal)
      } catch (error) {
        // A person who has gone to another page no longer waits for this file.
        if (await isAbandoned()) return
        setRefusal(null)
        reportFailure('file', failureOfDeviceRead(error, onlineRef.current))
        throw error
      }
      const text = textForAIOf(found)
      const same = returned && text !== undefined && pageForward(returned, textKey(text))
      if (returned && same) {
        if (await isAbandoned()) return
        const unanswered = reviewAhead(returned)?.unansweredList
        if (unanswered) await readListAgain({ ...unanswered, text }, returnToStart)
        else keepRefusal(() => openReviewAhead(() => same))
        return
      }
      if (await isAbandoned()) return
      if (returned && review.isEdited && !(await askDiscard())) {
        returnToStart()
        return
      }
      const decision = await decideReader(text, isAbandoned)
      if (!decision) return
      // Files refused during the read had no other page to say so.
      keepRefusal(() => {
        if (returned) {
          review.reset()
          move(() => sourcePageOpened(START, 'file'))
        }
        goOnWith(decision, 'file', file, found)
      })
    })
    setFileRead(read)
  }

  const readPaste = () => {
    if (text.trim() === '') return undefined
    const key = textKey(text)
    const ahead = goOnAhead(key, text)
    if (ahead !== null) return ahead
    if (playlistServiceOf(text)) {
      void replaceColumns(() => {
        move((current) => pageOpened(current, { name: 'link' }, key))
        setPlaylistLink(text.trim())
        reportSource('playlist')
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
        failure = pasteError(error)
      }
      const hasChanged = () => textKey(textRef.current) !== key
      if ((await isAbandoned()) || hasChanged()) return
      // Read before the question, so a text that is refused never costs the person their edits.
      if (!found) {
        reportFailure('paste', failureOfDeviceRead(failure, onlineRef.current))
        throw failure
      }
      if (!(await canReplaceColumns())) return
      const decision = await decideReader(textForAIOf(found), isAbandoned)
      if (!decision || hasChanged()) return
      if (review.isEdited) review.reset()
      goOnWith(decision, 'paste', key, found)
    })
  }

  /**
   * Go to the review with the tunes of a playlist. A part has itself as the basis, so Continue on
   * the same link reads the playlist again.
   */
  const reviewPlaylist = (link: string, read: PlaylistRead) => {
    const { name, tunes, position, stop } = read
    const isWhole = stop === null
    receive('playlist', isWhole ? link : read, {
      kind: 'tunes',
      tunes,
      reader: 'playlist',
      playlistService: playlistServiceOf(link) ?? undefined,
      listName: name ?? undefined,
      unreadCount: isWhole && position !== null ? 1 : 0,
    })
  }

  const playlistStopText = (stop: NonNullable<PlaylistRead['stop']>) => {
    if (stop === 'offline') return IMPORT_OFFLINE
    if (stop === 'not_found') return PLAYLIST_NOT_OPEN
    if (stop === 'too_slow') return SERVICE_TOO_SLOW
    if (stop === 'failed') return PLAYLIST_FAILED
    return photosBlockRef.current === 'unavailable'
      ? PHOTOS_AND_PLAYLISTS_UNAVAILABLE
      : PLAYLISTS_UNAVAILABLE
  }

  /** Read a playlist, from the start or on from where a read stopped. */
  const readTracks = async (link: string, from?: PlaylistRead) => {
    // The review ahead stays until the read gives tunes to replace it.
    move((current) => passingPageOpened(current, { name: 'reading', what: 'playlist' }))
    setPlaylistCount(from?.tunes.length ?? 0)
    const isAbandoned = abandonedTest()
    const signal = startRequest()
    const read = await readPlaylist(link, {
      send: engine.readPlaylist,
      signal,
      from,
      onProgress: (count) => {
        if (!signal.aborted) setPlaylistCount(count)
      },
    })
    if (await isAbandoned()) return
    reportFailure('playlist', failureOfPlaylist(read))
    keepRefusal(() => {
      if (read.stop === null) reviewPlaylist(link, read)
      else if (read.tunes.length > 0) setPlaylistPart(read)
      else {
        move(passingPageLeft)
        refuse(playlistStopText(read.stop))
      }
    })
  }

  const playlistUrl = playlistLink.trim()
  const isSpotify = isSpotifyLink(playlistUrl)
  const canReadPlaylist = playlistUrl !== '' && !isSpotify
  const readPlaylistLink = () => {
    if (!canReadPlaylist || goForward(playlistUrl)) return
    if (!playlistServiceOf(playlistUrl)) {
      refuse(NOT_A_PLAYLIST_LINK)
      reportFailure('playlist', 'other')
    } else if (!review.isEdited) void readTracks(playlistUrl)
    else {
      void askDiscard().then((isDiscarded) => {
        if (isDiscarded) void readTracks(playlistUrl)
      })
    }
  }

  const sheetsLoadProblem = googleSheets.hasFailedToLoad ? 'not_loaded' : null
  const sheetsProblem = online ? sheetsLoadProblem : 'offline'
  const chooseSheet = () => {
    if (googleSheets.isAwayNow()) return
    clearFileErrors()
    // A person who returned with Google's window still open chooses again, and only that counts.
    requestStop.current?.abort()
    const signal = startRequest()
    const isAbandoned = abandonedTest()
    void fileAction.attempt(async () => {
      const result = await googleSheets.choose(signal, isAbandoned)
      if ((await isAbandoned()) || signal.aborted) return
      if (result.kind === 'read') {
        const { workbook, title } = result
        const found: FoundData = { kind: 'workbook', workbook, title }
        // Asked only now, as a question before Google's window would keep it from opening.
        void replaceColumns(() => receive('google_sheets', workbook, found))
        return
      }
      reportFailure('google_sheets', failureOfSheet(result, onlineRef.current))
      // The page itself says that there is no connection.
      if (result.kind !== 'cancelled' && onlineRef.current) {
        refuse(SHEET_FAILURE_TEXTS[result.kind])
      }
    })
  }

  /** Why photos past the first `added` were left out. */
  const leftOutText = (added: number) => {
    const pagesLeft = allowance.allowance && photoPagesLeft(allowance.allowance)
    if (pagesLeft === null || steps.room === MOST_PAGES - photos.length) {
      return photosLeftOutText(added, { kind: 'import', most: MOST_PAGES })
    }
    const isFree = allowance.allowance && freeReadsLeft(allowance.allowance) !== null
    return photosLeftOutText(added, { kind: isFree ? 'free' : 'month', left: pagesLeft })
  }

  const openFiles = (files: File[]) => {
    if (review.pending || googleSheets.isAwayNow()) return
    if (question.current || files.length === 0) return
    // Another page would stop the reads, and the pages sent now would be paid for twice.
    if (placeRead !== null || check) return
    const reason = refusalOf(files)
    if (reason !== null) {
      refuse(reason)
      reportFailure('file', 'unreadable_file')
      return
    }
    const [first] = files
    if (first && !isPhoto(first)) {
      if (textFileReturned(history)) readFile(first)
      else void replaceColumns(() => readFile(first))
      return
    }
    const noPhotos = online ? photosBlockText(allowance) : IMPORT_OFFLINE
    if (noPhotos !== null) {
      // The page of the sources says it over their rows.
      if (page.name !== 'source') refuse(noPhotos)
      const { photosBlock } = allowance
      reportFailure('photo', online && photosBlock ? failureOfBlock(photosBlock) : 'offline')
      return
    }
    const added = files.slice(0, steps.room)
    const notice = added.length < files.length ? leftOutText(added.length) : null
    if (page.name === 'photos') {
      clearFileErrors()
      isAtPhotos.current = true
      photoPages.add(added)
      if (notice !== null) refuse(notice)
      return
    }
    void replaceColumns(() => {
      reportSource('photo')
      isAtPhotos.current = true
      void openPhotos(() => START, notice)
      photoPages.add(added)
    })
  }
  const isDraggingFiles = useWindowFileDrop(active && !googleSheets.isAway, openFiles)

  const cancel = async (toPremium = false) => {
    if (review.pending || googleSheets.isAwayNow()) return
    if (hasData && !(await askDiscard())) return
    setWantsPremium(toPremium)
    // The end of the session comes with the next render, and nothing may be sent until then.
    moves.current += 1
    setClosing(true)
  }
  // The browser's Back would leave the page under the sheet, and the import with it.
  useBackGuard({
    holds: (byApp) => asksBeforeLeaving && !byApp,
    onHeld: () => void cancel(),
  })

  const allowAI = () => {
    if (page.name !== 'permission') return undefined
    const { kind } = page
    const { isLast, saved } = permission.allow(questionOf(page))
    const isAbandoned = abandonedTest()
    return fileAction.attempt(async () => {
      await saved
      if ((await isAbandoned()) || !isLast()) return
      permission.keepYes(kind)
      analytics.send('ai_reading_answered', { kind, allowed: true })
      if (page.kind === 'text') void readTextWithAI(page.list)
      // Photos can have been left out before the question.
      else keepRefusal(() => move((current) => sourcePageOpened(current, 'photos')))
    })
  }

  const refuseAI = () => {
    if (page.name !== 'permission') return
    const { kind } = page
    const { isLast, saved } = permission.refuse(questionOf(page))
    if (page.kind === 'text') textRead.refuse(page.list.text)
    else pageReads.refuse()
    void fileAction.attempt(() => saved)
    // After the press, as Allow can be pressed in the same moment.
    queueMicrotask(() => {
      if (!isLast()) return
      analytics.send('ai_reading_answered', { kind, allowed: false })
      if (page.kind === 'text') goOnByRules(page.list, 'not_now', { isTurnedOff: false })
      else if (steps.hasReadTunes) {
        // The pages that were read need no yes, so the person goes on with them.
        move((current) => sourcePageOpened(current, 'photos'))
        reviewReadPhotos()
      } else back()
    })
  }

  const canGoBack = history.at > 0 || check !== null
  const placeChecked = check?.what === 'photos' ? check.place : null

  return {
    page: check ? CHECK_PAGES[check.what] : page,
    canGoBack,
    back,
    openSource: (name) => {
      const isAhead = history.visits[history.at + 1]?.page.name === name
      const step = () => {
        reportSource(SOURCE_OF_PAGE[name])
        isAtPhotos.current = name === 'photos'
        if (name === 'photos') void openPhotos((current) => current)
        else move((current) => sourcePageOpened(current, name))
      }
      if (isAhead) step()
      else void replaceColumns(step)
    },
    receive,
    goForward: () => (googleSheets.isAwayNow() ? undefined : (goOnAhead() ?? undefined)),
    canGoForward: pageForward(history) !== null,
    text,
    // New text is the person's answer to a refused file.
    setText: (next) => {
      setText(replaceUnstorableCharacters(next))
      clearFileErrors()
    },
    readPaste,
    playlist: {
      link: playlistLink,
      // A new link is the person's answer to a refused one.
      setLink: (link) => {
        setPlaylistLink(link)
        clearFileErrors()
      },
      isSpotify,
      canRead: canReadPlaylist,
      read: readPlaylistLink,
      count: playlistCount,
      part: playlistPart,
      readOn: () => {
        if (playlistPart) void readTracks(playlistUrl, playlistPart)
      },
      takePart: () => {
        if (playlistPart) reviewPlaylist(playlistUrl, playlistPart)
      },
    },
    sheets: {
      load: googleSheets.load,
      read: googleSheets.read,
      isAway: googleSheets.isAway,
      onHidden: googleSheets.onHidden,
      canChoose: online && googleSheets.isLoaded,
      problem: sheetsProblem,
      choose: chooseSheet,
    },
    lookup,
    photos: {
      pages: photos,
      results,
      placeRead: placeRead ?? placeChecked,
      allowance: allowance.allowance,
      block: allowance.photosBlock,
      awaitsFreeLimit: allowance.awaitsFreeLimit,
      uses: steps.uses,
      room: steps.room,
      canContinue: steps.next !== null,
      canRemove: steps.canRemove,
      canRetry: steps.canRetry,
      remove: ({ id }) => {
        clearFileErrors()
        photoPages.remove(id)
      },
      read: readPhotos,
      retry: (photo) => void readPhotoAgain(photo),
      canReview: placeRead === null && check === null && steps.hasReadTunes,
      review: reviewReadPhotos,
    },
    allowAI,
    refuseAI,
    getPremium: () => void cancel(true),
    wantsPremium,
    openFiles,
    fileRead,
    isDraggingFiles,
    chooseTab: (index) => {
      const tab = page.name === 'tab' ? page.workbook.tabs[index] : undefined
      if (page.name !== 'tab' || !tab || goForward(tab)) return
      const { source, workbook } = page
      void replaceColumns(() => openColumns(source, tab, tableOfTab(tab, workbook)))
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
      void replaceReview(() => {
        const reviewPage = startTableReview(page, choices)
        move((current) => pageOpened(current, reviewPage, page))
      })
    },
    review,
    leftToChoose: review.leftToChoose + leftInReviewColumns(page),
    canAdd: review.canAdd && leftInReviewColumns(page) === 0,
    editTune: (row) => move((current) => pageOpened(current, { name: 'edit', row })),
    openSetForAll: () => move((current) => pageOpened(current, { name: 'set_for_all' })),
    hasData,
    error: review.error ?? refusal?.reason ?? fileAction.error,
    refusalId: refusal?.id ?? 0,
    restart: () => move(() => START),
    cancel: () => void cancel(),
    dismiss: () => {
      if (hasData && canGoBack) back()
      else void cancel()
    },
    closing,
  }
}

/** Who reads a list in text: AI, with a question first or without, or the rules, for a reason. */
type TextReader = 'ai' | 'question' | NotSentReason

interface ReaderDecision {
  reader: TextReader
  /** Whether the person turned AI off on this device. Only for what the review says. */
  isTurnedOff: boolean
}

/** Take the tunes of the rules, with whether AI should have read them, and whether it still can. */
function foundByRules(list: TextForAI, outcome: AITextOutcome, isTurnedOff: boolean): FoundTunes {
  return {
    ...list.found,
    isReadWithoutAI: isReadWithoutAI(outcome, { isTurnedOff }),
    unansweredList: canTryAIAgain(outcome) ? list : undefined,
  }
}

function originOfColumns({ source, table }: ColumnsPageData): ReviewOrigin {
  return { source, reader: 'table', readKey: table.readKey ?? table }
}

function questionOf(page: Extract<ImportPage, { name: 'permission' }>): AIQuestion {
  return page.kind === 'text' ? { kind: 'text', text: page.list.text } : { kind: 'photos' }
}

function textForAIOf(found: FoundData): string | undefined {
  return found.kind === 'tunes' ? found.textForAI : undefined
}

/** Make the table of a tab. The tab is the key of its read, as each choice of it makes a table. */
function tableOfTab(tab: Workbook['tabs'][number], { date1904 }: Workbook): FoundTable {
  return { rows: tab.rows, readKey: tab, fromMarkdown: false, date1904, otherTunes: [] }
}

/** The error of a paste that was not read, with a message for the person when one is known. */
function pasteError(error: unknown): unknown {
  if (error instanceof ImportReadError) {
    return new Error(readErrorMessage(error, 'paste'), { cause: error })
  }
  return error instanceof ReaderLoadError ? new Error(PASTE_NOT_LOADED, { cause: error }) : error
}
