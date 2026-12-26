import { useCallback, useMemo, useState } from 'react'
import type { Instrument } from '../../api/vocabulary'
import { usePlayingRecordings } from '../../billing/usePlayingRecordings'
import type { ConfirmQuestion } from '../../ui/confirmQuestion'
import type { RowAction } from '../../ui/rowTypes'
import { readSearchQuery, writeSearchQuery } from '../../ui/searchSession'
import { freeCount, limitCount } from '../plan/planCopy'
import { NO_INSTRUMENTS, useInstruments } from '../settings/useInstruments'
import {
  arrangedViews,
  arrangeRecordings,
  recordingCountLabel,
  type FiledArrangement,
  type SortChoice,
} from './arrangeRecordings'
import { setRecordingsSort, useRecordingsSort } from './recordingsSort'
import { useAudioImport } from './useAudioImport'
import { useRecordingActionsWith } from './useRecordingActionsWith'
import {
  DEFAULT_RECORDINGS_FILTERS,
  filterRecordings,
  hasNoLocation,
  hiddenRecordingsResets,
  recordingFilterChoices,
  setRecordingsFilterCount,
  visibleRecordingsFilters,
  type RecordingFilterChoices,
  type RecordingsFilterField,
  type RecordingsFilters,
} from './recordingsFilters'
import { useRecordingsFilters } from './useRecordingsFilters'
import { useRecordingsWithFiles, type RecordingView } from './useRecordings'

const NO_VIEWS: RecordingView[] = []

export interface RecordingsScreenOptions {
  confirm: (question: ConfirmQuestion) => Promise<boolean>
}

export interface RecordingsScreen {
  /** False until the recordings, the filters, and the instruments played have been read. */
  ready: boolean
  /** Every stored recording, whatever the filters and search. */
  total: number
  /** Whether any stored recording has coordinates, whatever the filters and search. */
  hasLocations: boolean
  /** How many recordings the filters and search leave showing. */
  listed: number
  /** "24 recordings", "2 of 5 free recordings" on a plan with a limit, or "3 of 24 recordings"
   * when narrowed. Null with no recordings and no limit. */
  countLabel: string | null
  unfiled: RecordingView[]
  filed: FiledArrangement
  /** Every listed recording in screen order: the unfiled, then the filed. */
  listedViews: RecordingView[]
  sort: SortChoice
  setSort: (choice: SortChoice) => void
  query: string
  /** Sets the query and keeps it for the rest of the session. */
  setQuery: (value: string) => void
  /** The instruments the musician plays, empty until they are read. */
  instruments: ReadonlySet<Instrument>
  /** The filters offered, in sheet order. */
  filterFields: readonly RecordingsFilterField[]
  /** The filters the list shows by: none set until the stored ones are read. Once the instruments
   * are read, a tuning that is not offered reads as Any. */
  filters: RecordingsFilters
  setFilters: (patch: Partial<RecordingsFilters>) => void
  /** The values each filter offers, from every stored recording. */
  filterChoices: RecordingFilterChoices
  /** How many filters are set. */
  setCount: number
  /**
   * Whether the Filters control shows: once loaded, and only while a recording exists or a
   * filter is set, so a set filter keeps its way back to Any.
   */
  showsFilters: boolean
  /** One line for every refusal the list reports, uploads included. */
  error: string | null
  /** Takes an upload's refusal, and null as a fresh pick clears the line. */
  setError: (message: string | null) => void
  retry: (view: RecordingView, kind: 'upload' | 'transcode') => void
  actionsFor: (view: RecordingView) => RowAction[]
  /** Adds dropped or picked audio files as unfiled recordings, reporting on `error`. */
  importFiles: (files: File[]) => Promise<void>
}

/** Everything the Recordings screen reads and does. */
export function useRecordingsScreen({ confirm }: RecordingsScreenOptions): RecordingsScreen {
  const loadedViews = useRecordingsWithFiles()
  const [storedFilters, updateFilters] = useRecordingsFilters()
  const instruments = useInstruments()
  const ready =
    loadedViews !== undefined && storedFilters !== undefined && instruments !== undefined
  const filterFields = useMemo(
    () => visibleRecordingsFilters(instruments ?? NO_INSTRUMENTS),
    [instruments],
  )
  // A filter the musician cannot see must not narrow the list, and every write forgets it, so
  // turning an instrument back on later does not bring a stale filter back with it.
  // Until the instruments are read, none is known to be hidden.
  const resets = useMemo(
    () => (instruments === undefined ? {} : hiddenRecordingsResets(filterFields)),
    [instruments, filterFields],
  )
  const filters = useMemo(
    () => ({ ...(storedFilters ?? DEFAULT_RECORDINGS_FILTERS), ...resets }),
    [storedFilters, resets],
  )
  const setFilters = useCallback(
    (patch: Partial<RecordingsFilters>) => updateFilters({ ...resets, ...patch }),
    [resets, updateFilters],
  )
  const views = loadedViews ?? NO_VIEWS
  const { error, setUploadError, retry, actionsFor } = useRecordingActionsWith({
    confirm,
  })

  const hasLocations = useMemo(() => views.some((view) => !hasNoLocation(view)), [views])
  const filterChoices = useMemo(() => recordingFilterChoices(views), [views])
  const shown = useMemo(() => filterRecordings(views, filters), [views, filters])

  const setCount = setRecordingsFilterCount(filters)
  const showsFilters = ready && (views.length > 0 || setCount > 0)

  const sort = useRecordingsSort()
  const [query, setQueryState] = useState(() => readSearchQuery('recordings'))
  const setQuery = (value: string) => {
    setQueryState(value)
    writeSearchQuery('recordings', value)
  }
  const arrangement = useMemo(() => arrangeRecordings(shown, sort, query), [shown, sort, query])
  const listedViews = useMemo(() => arrangedViews(arrangement), [arrangement])
  const listed = listedViews.length

  const playing = usePlayingRecordings()
  const narrowed = listed < views.length
  const countLabel =
    (narrowed ? null : limitCount(playing, freeCount)) ??
    (views.length > 0 ? recordingCountLabel(listed, views.length) : null)

  const importFiles = useAudioImport(null, setUploadError)

  return {
    ready,
    total: views.length,
    hasLocations,
    listed,
    countLabel,
    unfiled: arrangement.unfiled,
    filed: arrangement.filed,
    listedViews,
    sort,
    setSort: setRecordingsSort,
    query,
    setQuery,
    filterFields,
    instruments: instruments ?? NO_INSTRUMENTS,
    filters,
    setFilters,
    filterChoices,
    setCount,
    showsFilters,
    error,
    setError: setUploadError,
    retry,
    actionsFor,
    importFiles,
  }
}
