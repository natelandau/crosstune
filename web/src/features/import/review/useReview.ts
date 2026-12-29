import { useEffect, useMemo, useRef, useState } from 'react'
import type { Instrument, TuneStatus } from '../../../api/vocabulary'
import { useAuthSession } from '../../../auth/AuthContext'
import { useDb } from '../../../db/DbProvider'
import { storedNewTuneStatus, type CatalogEntry } from '../../../db/types'
import { instrumentsFrom } from '../../../domain/instruments'
import { useAction } from '../../../ui/useAction'
import { useAnalytics } from '../../../usage/AnalyticsProvider'
import { countBucket } from '../../../usage/buckets'
import type { ImportReader, ImportSource } from '../../../usage/events'
import { sameText } from '../../../text/fold'
import { replaceName } from '../../../text/names'
import { useCatalog } from '../../catalog/useCatalog'
import { useActiveLists } from '../../lists/useLists'
import { useSettingsRow } from '../../settings/useSettingsRow'
import type { FoundTune } from '../foundTune'
import type { ReadKey } from '../importPages'
import { CHOSEN_LIST_GONE, importListName, MERGE_TUNE_GONE } from '../importCopy'
import {
  importTunes,
  ListGoneError,
  TuneGoneError,
  UnansweredNameError,
  type ImportListChoice,
  type ImportResult,
} from '../importTunes'
import { planImport } from './planImport'
import { withoutRefusedLinks } from './refusedLinks'
import {
  buildRows,
  cutTitle,
  needsTitle,
  withCutTitle,
  type ReviewRow,
  type RowToWrite,
} from './reviewModel'
import {
  answersForCatalog,
  currentAnswers,
  keepBothForAll,
  mergeAll,
  reviewSameNames,
  rowsOfGoneTunes,
  type Answer,
  type Answers,
  type Question,
} from './sameName'
import {
  answerTunings,
  settleTunings,
  type ChangedInstruments,
  type SettledTunings,
  type TuningAnswer,
} from './tunings'

/** The list choice's picker value: null adds to no list, `NEW_LIST` to a new one, else a list id. */
export type ImportListKey = string | null

// No list id can be it: ids are UUIDs, which never hold a NUL.
export const NEW_LIST = '\u0000new'

interface StartOptions {
  /** The name for a new list, in place of one with the date. */
  listName?: string
  /** How many more tunes the source holds past the import limit, which were not read. */
  unreadCount?: number
}

/** Where the tunes of a review came from, for analytics. */
export interface ReviewOrigin {
  source: ImportSource
  reader: ImportReader
  readKey: ReadKey
}

/** A review of the same read is reported once until its tunes are added. */
function reportKeyOf({ source, reader, readKey }: ReviewOrigin): ReadKey {
  return typeof readKey === 'string' ? JSON.stringify([source, reader, readKey]) : readKey
}

/** The tunes that fill a review. */
interface FilledReview {
  origin: ReviewOrigin
  rows: ReviewRow[]
  dropped: number
}

interface ReviewFill {
  /** Different for each fill, also one with the same tunes. */
  number: number
  /** Null for an empty review, so no row is ever without its origin. */
  filled: FilledReview | null
}

const NO_ROWS: ReviewRow[] = []

export interface ReviewSession {
  /** Start over with the tunes that a source found, or the same ones read in another way. */
  start: (tunes: readonly FoundTune[], origin: ReviewOrigin, options?: StartOptions) => void
  reset: () => void
  /**
   * Take the tunes that a later lookup named, one for each row, in place of those with no title.
   * Every other row, edit, and answer stays.
   */
  nameUntitledTunes: (tunes: readonly FoundTune[]) => void
  /** True once the person changed or answered something, so a new start would lose it. */
  isEdited: boolean

  rows: ReviewRow[]
  /** How many tunes past the import limit were left out. */
  dropped: number
  changeTune: (key: string, changes: Partial<FoundTune>) => void
  setIncluded: (key: string, included: boolean) => void
  /** Carry a rename of a person everywhere into the rows, which hold the name too. */
  renameLearnedFrom: (from: string, to: string) => void

  /** The same-name questions, answered ones included. */
  questions: Question[]
  answer: (row: string, answer: Answer) => void
  mergeAll: () => void
  keepBothForAll: () => void

  /** The instruments the musician plays. */
  played: ReadonlySet<Instrument>
  /** What to ask or say about tunings that name no instrument. */
  tunings: SettledTunings<RowToWrite>
  tuningAnswer: TuningAnswer | null
  answerTunings: (answer: TuningAnswer) => void
  /** The answers in place of the instruments that were chosen with no question. */
  changedInstruments: ChangedInstruments
  changeInstrument: (assumed: Instrument, answer: TuningAnswer) => void
  /** The instruments that Add turns on in Settings. */
  turnsOn: Instrument[]

  /** The status that every row has, or null when they differ. */
  status: TuneStatus | null
  setStatusForAll: (status: TuneStatus) => void
  /** The status of a tune whose source gave none, from the New Tunes setting. */
  defaultStatus: TuneStatus
  listKey: ImportListKey
  setListKey: (key: ImportListKey) => void
  lists: { id: string; name: string }[]
  listName: string
  setListName: (name: string) => void

  /** The rows that Add writes, with every answer so far. */
  rowsToWrite: RowToWrite[]
  /**
   * The questions without an answer and the checked rows without a title. The question about
   * tunings counts as one.
   */
  leftToChoose: number
  /** How many new tunes Add creates. */
  addCount: number
  /** How many rows Add merges into tunes of the catalog. */
  mergeCount: number
  canAdd: boolean
  add: () => Promise<void> | undefined
  error: string | null
  clearError: () => void
  pending: boolean
}

const NO_TUNINGS: SettledTunings<RowToWrite> = {
  rows: [],
  assumed: [],
  assumedTunings: [],
  waiting: [],
  ask: [],
}

/**
 * The review of one import: its rows, the answers about them, the values set for all of them, and
 * the write. Nothing merges, and Add does nothing, until every question has an answer.
 *
 * @param isActive - False while the import is closed, which pauses the reads.
 * @param isSettled - False while the way the tunes are read still waits for a choice, which holds
 *   the report of the review.
 * @param onAdded - Called when the write is done and the review is empty again.
 */
export function useReview(
  isActive: boolean,
  isSettled: boolean,
  onAdded: (result: ImportResult) => void,
): ReviewSession {
  const db = useDb()
  const { userId } = useAuthSession()
  const analytics = useAnalytics()
  const { error, pending, attempt, clear } = useAction()
  const latestCatalog = useCatalog(isActive)
  const settings = useSettingsRow(isActive)
  const activeLists = useActiveLists()

  const [catalog, setCatalog] = useState<CatalogEntry[] | undefined>(undefined)
  const [{ filled }, setFill] = useState<ReviewFill>({ number: 0, filled: null })
  const origin = filled?.origin
  const rows = filled?.rows ?? NO_ROWS
  const setRows = (change: (current: ReviewRow[]) => ReviewRow[]) =>
    setFill(({ number, filled }) => ({
      number,
      filled: filled && { ...filled, rows: change(filled.rows) },
    }))
  const [answers, setAnswers] = useState<Answers>(new Map())
  // The rows that lost their merge as its tune was deleted, until the person knows.
  const [goneRows, setGoneRows] = useState<readonly string[]>([])
  const [tuningAnswer, setTuningAnswer] = useState<TuningAnswer | null>(null)
  const [changedInstruments, setChangedInstruments] = useState<ChangedInstruments>(new Map())
  const [listKey, setListKey] = useState<ImportListKey>(null)
  // The chosen list was deleted, until the person knows or chooses again.
  const [isListGone, setIsListGone] = useState(false)
  const [listName, setListName] = useState('')
  const [isEdited, setIsEdited] = useState(false)

  const names = useMemo(
    () => (catalog ? reviewSameNames(rows, catalog, answers) : null),
    [rows, catalog, answers],
  )
  const played = useMemo(() => instrumentsFrom(settings), [settings])
  const settled = useMemo(() => {
    if (!names || settings === undefined) return NO_TUNINGS
    return settleTunings(names.rowsToWrite, played, changedInstruments)
  }, [names, settings, played, changedInstruments])

  // Not while Add writes: the tunes it adds would ask about their own rows.
  if (!pending && latestCatalog !== catalog) {
    setCatalog(latestCatalog)
    if (names && latestCatalog) {
      setAnswers(answersForCatalog(rows, latestCatalog, answers, names.questions))
      const gone = rowsOfGoneTunes(names.questions, latestCatalog)
      if (gone.length > 0) setGoneRows([...goneRows, ...gone])
    }
  } else if (names) {
    // Stores only the answers in use after every change to the rows, the catalog, or the answers.
    // An answer to a question that went away would otherwise settle a later one, unseen.
    const used = currentAnswers(names.questions)
    if (used.size !== answers.size) setAnswers(used)
    if (tuningAnswer !== null && settled.waiting.length === 0) setTuningAnswer(null)
    const stillAssumed = [...changedInstruments].filter(([one]) => settled.assumed.includes(one))
    if (stillAssumed.length !== changedInstruments.size) {
      setChangedInstruments(new Map(stillAssumed))
    }
  }

  const isExistingList = listKey !== null && listKey !== NEW_LIST
  if (!pending && isExistingList && activeLists?.every(({ id }) => id !== listKey)) {
    setListKey(null)
    setIsListGone(true)
  }

  const rowsToWrite = useMemo(
    () => (tuningAnswer === null ? settled.rows : answerTunings(settled.rows, tuningAnswer)),
    [settled, tuningAnswer],
  )

  const defaultStatus = storedNewTuneStatus(settings)
  const turnsOn = useMemo(
    () =>
      planImport(rowsToWrite, defaultStatus).turnOn.filter((instrument) => !played.has(instrument)),
    [rowsToWrite, defaultStatus, played],
  )

  /** The reads whose review was reported, until tunes are added or the import closes. */
  const reportedReads = useRef(new Set<ReadKey>())
  useEffect(() => {
    if (!isActive) reportedReads.current.clear()
    if (!isActive || !origin || !names || !isSettled) return
    const key = reportKeyOf(origin)
    if (reportedReads.current.has(key)) return
    reportedReads.current.add(key)
    analytics.send('import_reviewed', {
      import_source: origin.source,
      reader: origin.reader,
      count_bucket: countBucket(rows.length),
      duplicate_bucket: countBucket(names.questions.length),
      has_warnings: rows.some((row) => row.shortened),
    })
  }, [isActive, names, rows, analytics, origin, isSettled])

  const statuses = new Set(rows.map(({ tune }) => tune.status ?? defaultStatus))
  const [firstStatus = defaultStatus] = statuses

  // A row with no title has no name to add it by, so it waits as an open question does.
  const openRows = new Set([
    ...(names?.questions.flatMap(({ row, answer }) => (answer ? [] : row)) ?? []),
    ...rows.flatMap((row) => (needsTitle(row) ? row.key : [])),
  ])
  const tuningsWait = settled.waiting.length > 0 && tuningAnswer === null
  const leftToChoose = openRows.size + (tuningsWait ? 1 : 0)
  const answered = rowsToWrite.filter((row) => !openRows.has(row.key))
  const canAdd = leftToChoose === 0 && rowsToWrite.length > 0 && !pending

  const chooseList = (key: ImportListKey) => {
    setListKey(key)
    setIsListGone(false)
  }

  const clearAnswers = (name = importListName(new Date())) => {
    setAnswers(new Map())
    setGoneRows([])
    setTuningAnswer(null)
    setChangedInstruments(new Map())
    chooseList(null)
    setListName(name)
    setIsEdited(false)
    clear()
  }

  const start = (
    tunes: readonly FoundTune[],
    origin: ReviewOrigin,
    { listName, unreadCount = 0 }: StartOptions = {},
  ) => {
    setFill((current) => {
      const number = current.number + 1
      const { rows, dropped } = buildRows(tunes.map(withoutRefusedLinks), number)
      return { number, filled: { origin, rows, dropped: dropped + unreadCount } }
    })
    clearAnswers(listName)
  }

  const reset = () => {
    setFill(({ number }) => ({ number, filled: null }))
    clearAnswers()
  }

  const nameUntitledTunes = (tunes: readonly FoundTune[]) =>
    setRows((current) =>
      current.map((row, index) => {
        const named = tunes[index]
        return named && row.tune.title === '' ? { ...row, ...withCutTitle(named) } : row
      }),
    )

  /** Make a handler that also records that the person changed the review. */
  const edit =
    <Args extends unknown[]>(change: (...args: Args) => void) =>
    (...args: Args) => {
      setIsEdited(true)
      change(...args)
    }

  const changeRow = (key: string, change: (row: ReviewRow) => ReviewRow) =>
    setRows((current) => current.map((row) => (row.key === key ? change(row) : row)))

  const forget = (keys: readonly string[]) =>
    setAnswers((current) => new Map([...current].filter(([row]) => !keys.includes(row))))

  /** Take rows whose person knows that the tune is gone, or chose again, off the ones to tell. */
  const settleGone = (keys: readonly string[]) =>
    setGoneRows((current) => current.filter((row) => !keys.includes(row)))

  const answerAll = (next: Answers) => {
    setAnswers(next)
    settleGone([...next.keys()])
  }

  const changeTune = (key: string, changes: Partial<FoundTune>) => {
    if (changes.title === undefined) {
      changeRow(key, (row) => ({ ...row, tune: { ...row.tune, ...changes } }))
      return
    }
    const title = cutTitle(changes.title)
    // An edit replaces the cut title, so the row no longer says that it was cut.
    changeRow(key, (row) => ({
      ...row,
      tune: { ...row.tune, ...changes, title },
      shortened: false,
    }))
    forget([key])
    settleGone([key])
  }

  const listChoice = (): ImportListChoice => {
    if (listKey === null) return { kind: 'none' }
    if (listKey === NEW_LIST)
      return { kind: 'new', name: listName.trim() || importListName(new Date()) }
    return { kind: 'existing', listId: listKey }
  }

  const write = async ({ source, reader }: ReviewOrigin) => {
    const untold = rows.flatMap(({ key, included }) =>
      included && goneRows.includes(key) ? key : [],
    )
    if (untold.length > 0) {
      settleGone(untold)
      throw new Error(MERGE_TUNE_GONE)
    }
    if (isListGone) {
      setIsListGone(false)
      throw new Error(CHOSEN_LIST_GONE)
    }
    const list = listChoice()
    let result: ImportResult
    try {
      result = await importTunes(db, {
        ...planImport(rowsToWrite, defaultStatus),
        list,
        settingsUserId: userId,
        reviewedUserTuneIds: new Set(catalog?.map(({ userTune }) => userTune.id)),
      })
    } catch (failure) {
      if (failure instanceof UnansweredNameError) forget(failure.rows)
      if (failure instanceof ListGoneError) {
        setListKey(null)
        throw new Error(CHOSEN_LIST_GONE, { cause: failure })
      }
      if (!(failure instanceof TuneGoneError)) throw failure
      if (failure.isListGone) {
        setListKey(null)
        setIsListGone(true)
      }
      forget(failure.rows)
      throw new Error(MERGE_TUNE_GONE, { cause: failure })
    }
    const listed = countBucket(result.listed)
    if (result.listId && result.listCreated) {
      analytics.send('list_created', { list_id: result.listId, count_bucket: listed })
    } else if (result.listId && result.listed > 0) {
      analytics.send('tunes_added_to_list', { list_id: result.listId, count_bucket: listed })
    }
    analytics.send('import_completed', {
      import_source: source,
      reader,
      count_bucket: countBucket(result.added),
      merged_bucket: countBucket(result.merged),
      skipped_bucket: countBucket(rows.filter((row) => !row.included).length),
      list: list.kind,
    })
    // The next import can read the same text again, and its review is a new one.
    reportedReads.current.clear()
    reset()
    onAdded(result)
  }

  const add = () => {
    if (!canAdd || !origin) return undefined
    const work = attempt(() => write(origin))
    work.catch((failure: unknown) => {
      // The question that now shows on the row says what to do. The work still fails, so its
      // button does not show that the tunes were added.
      if (failure instanceof UnansweredNameError) clear()
    })
    return work
  }

  return {
    start,
    reset,
    nameUntitledTunes,
    isEdited,
    rows,
    dropped: filled?.dropped ?? 0,
    changeTune: edit(changeTune),
    setIncluded: edit((key, included) => changeRow(key, (row) => ({ ...row, included }))),
    renameLearnedFrom: (from, to) =>
      setRows((current) =>
        current.map((row) => {
          const { learnedFromNames } = row.tune
          return learnedFromNames.some((name) => sameText(name, from))
            ? {
                ...row,
                tune: { ...row.tune, learnedFromNames: replaceName(learnedFromNames, from, to) },
              }
            : row
        }),
      ),
    questions: names?.questions ?? [],
    answer: edit((row, answer) => {
      setAnswers((current) => new Map(current).set(row, answer))
      settleGone([row])
    }),
    mergeAll: edit(() => {
      if (catalog) answerAll(mergeAll(rows, catalog, answers))
    }),
    keepBothForAll: edit(() => {
      if (catalog) answerAll(keepBothForAll(rows, catalog, answers))
    }),
    played,
    tunings: settled,
    tuningAnswer,
    answerTunings: edit(setTuningAnswer),
    changedInstruments,
    changeInstrument: edit((assumed, answer) =>
      setChangedInstruments((current) => new Map(current).set(assumed, answer)),
    ),
    turnsOn,
    status: statuses.size > 1 ? null : firstStatus,
    setStatusForAll: edit((status) =>
      setRows((current) => current.map((row) => ({ ...row, tune: { ...row.tune, status } }))),
    ),
    defaultStatus,
    listKey,
    setListKey: edit(chooseList),
    lists: (activeLists ?? []).map((list) => ({ id: list.id, name: list.name })),
    listName,
    setListName: edit(setListName),
    rowsToWrite,
    leftToChoose,
    addCount: answered.filter((row) => !row.mergeInto).length,
    mergeCount: answered.filter((row) => row.mergeInto).length,
    canAdd,
    add,
    error,
    clearError: clear,
    pending,
  }
}
