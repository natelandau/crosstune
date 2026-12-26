import { STATUSES, type Instrument, type TuneStatus } from '../../api/vocabulary'
import type { CatalogEntry, CatalogEntryWithAudio, LocalTune, LocalUserTune } from '../../db/types'
import { containsText, foldText, sameText } from '../../text/fold'
import { groupByFold } from '../../text/spelling'
import { countTunes, formatCount } from '../../text/format'
import { KEY } from '../../ui/keyName'
import { DETAIL_LABELS } from '../tune/detailFields'
import {
  isTuningKey,
  TUNING_KEYS,
  tuningForKey,
  tuningKeyInstrument,
  tuningLabel,
  type TuningKey,
} from '../../domain/instruments'
import { compareNames } from '../../text/collate'
import { completeRecord } from '../../domain/completeRecord'

/** One tuning facet per instrument, so each instrument's tunings filter on their own. */
export const FACETS = [
  'key',
  'tune_type',
  'mode',
  ...TUNING_KEYS,
  'genre',
  'time_signature',
  'composer',
  'learned_from',
] as const
export type Facet = (typeof FACETS)[number]

/** Each facet's label but a tuning's, which `facetLabel` gives. */
export const FACET_LABELS: Record<Exclude<Facet, TuningKey>, string> = {
  key: KEY,
  tune_type: DETAIL_LABELS.tune_type,
  mode: 'Mode',
  genre: 'Genre',
  time_signature: DETAIL_LABELS.time_signature,
  composer: DETAIL_LABELS.composer,
  learned_from: DETAIL_LABELS.learned_from,
}

/** A facet's label for a musician who plays `played`, which decide what a banjo is called. */
export function facetLabel(facet: Facet, played: ReadonlySet<Instrument>): string {
  return isTuningKey(facet) ? tuningLabel(tuningKeyInstrument(facet), played) : FACET_LABELS[facet]
}

/**
 * Every value an entry holds for a facet: one mode per part, one instrument's tuning from the
 * map, each name the user learned it from, each composer, or a tune column's one value.
 */
function facetValuesOf(
  { tune, userTune }: CatalogEntry,
  facet: Facet,
): readonly (string | null | undefined)[] {
  if (facet === 'learned_from') return userTune.learned_from_names
  if (facet === 'composer') return tune.composer_names
  if (facet === 'mode') return tune.modes
  if (!isTuningKey(facet)) return [tune[facet]]
  return [tuningForKey(tune.tunings, facet)]
}

/**
 * Every attribute the Missing filter can ask about, in the order the sheet lists them. The
 * learned fields read the user's own row, audio is a live recording or link, and every other
 * attribute reads the tune.
 */
export const MISSING_ATTRIBUTES = [
  'key',
  'mode',
  'tune_type',
  'genre',
  'time_signature',
  'composer',
  'part_structure',
  ...TUNING_KEYS,
  'learned_from',
  'learned_on',
  'audio',
] as const
export type MissingAttribute = (typeof MISSING_ATTRIBUTES)[number]

export const MISSING_LABELS: Record<Exclude<MissingAttribute, TuningKey>, string> = {
  ...FACET_LABELS,
  part_structure: DETAIL_LABELS.part_structure,
  learned_on: DETAIL_LABELS.learned_on,
  audio: 'Audio',
}

/** What the Missing filter calls an attribute, for a musician who plays `played`. */
export function missingLabel(attribute: MissingAttribute, played: ReadonlySet<Instrument>): string {
  return isTuningKey(attribute) ? facetLabel(attribute, played) : MISSING_LABELS[attribute]
}

export type CatalogFilters = Record<Facet, string> & {
  status: TuneStatus | 'all'
  archived: boolean
  missing: MissingAttribute | 'all'
}

/** One value per facet, typed as a complete record. */
function byFacet<T>(value: (facet: Facet) => T): Record<Facet, T> {
  return completeRecord(
    FACETS,
    FACETS.map((facet) => [facet, value(facet)] as const),
  )
}

export const DEFAULT_FILTERS: FiltersWithoutAudio = {
  status: 'all',
  ...byFacet(() => 'all'),
  archived: false,
  missing: 'all',
}

/**
 * The key filter for tunes with no key. Stored like any key, so it must never be a key a tune
 * can hold, the way `all` is not.
 */
export const NO_KEY = 'none'

export const META_CATALOG_FILTERS = 'catalog_filters'

function isStatus(value: unknown): value is TuneStatus {
  return typeof value === 'string' && (STATUSES as readonly string[]).includes(value)
}

/** The status a tune counts and filters under; one this client does not know reads as Unknown. */
export function effectiveStatus(userTune: Pick<LocalUserTune, 'status'>): TuneStatus {
  return isStatus(userTune.status) ? userTune.status : 'want_to_learn'
}

function isMissingAttribute(value: unknown): value is MissingAttribute {
  return typeof value === 'string' && (MISSING_ATTRIBUTES as readonly string[]).includes(value)
}

export function normalizeFilters(value: unknown): CatalogFilters {
  const stored = (typeof value === 'object' && value !== null ? value : {}) as Record<
    string,
    unknown
  >
  const text = (key: Facet) =>
    typeof stored[key] === 'string' ? (stored[key] as string) : DEFAULT_FILTERS[key]
  // The retired `unheard` flag reads as Missing Audio when no other Missing attribute is set.
  const missing = isMissingAttribute(stored.missing)
    ? stored.missing
    : stored.unheard === true
      ? 'audio'
      : 'all'
  // Only current facet keys are read, so a filter stored under a retired key reads as Any and
  // the next write drops it.
  return {
    status: isStatus(stored.status) || stored.status === 'all' ? stored.status : 'all',
    ...byFacet(text),
    archived: stored.archived === true,
    missing,
  }
}

/**
 * Every live user tune paired with its live tune, in storage order. Given the ids of tunes with
 * audio, each entry says whether it has any; without them, entries carry no audio field, so the
 * types keep the Missing Audio filter away from them.
 */
export function pairTunes(
  tunes: LocalTune[],
  userTunes: LocalUserTune[],
  withAudio: ReadonlySet<string>,
): CatalogEntryWithAudio[]
export function pairTunes(tunes: LocalTune[], userTunes: LocalUserTune[]): CatalogEntry[]
export function pairTunes(
  tunes: LocalTune[],
  userTunes: LocalUserTune[],
  withAudio?: ReadonlySet<string>,
): CatalogEntry[] {
  const tuneById = new Map(tunes.filter((s) => !s.deleted_at).map((s) => [s.id, s]))
  const entries: (CatalogEntry | CatalogEntryWithAudio)[] = []
  for (const userTune of userTunes) {
    if (userTune.deleted_at) continue
    const tune = tuneById.get(userTune.tune_id)
    if (!tune) continue
    entries.push(
      withAudio ? { tune, userTune, hasAudio: withAudio.has(tune.id) } : { tune, userTune },
    )
  }
  return entries
}

/** ``pairTunes`` sorted by title. */
export function catalogEntries(
  tunes: LocalTune[],
  userTunes: LocalUserTune[],
  withAudio: ReadonlySet<string>,
): CatalogEntryWithAudio[]
export function catalogEntries(tunes: LocalTune[], userTunes: LocalUserTune[]): CatalogEntry[]
export function catalogEntries(
  tunes: LocalTune[],
  userTunes: LocalUserTune[],
  withAudio?: ReadonlySet<string>,
): CatalogEntry[] {
  const entries = withAudio ? pairTunes(tunes, userTunes, withAudio) : pairTunes(tunes, userTunes)
  return entries.sort((a, b) => compareNames(a.tune.title, b.tune.title))
}

/** True when the query names the tune's title or an alternate title, as `sameText` compares them. */
export function titleMatches(tune: LocalTune, query: string): boolean {
  return hasText(query) && [tune.title, ...tune.alternate_titles].some((t) => sameText(t, query))
}

export function hideArchived<T extends CatalogEntry>(entries: T[], show: boolean): T[] {
  return show ? entries : entries.filter((entry) => !entry.userTune.archived_at)
}

/** Whether a value holds anything the fold keeps; whitespace or combining marks alone are blank. */
export function hasText(value: string | null | undefined): value is string {
  return value != null && foldText(value) !== ''
}

function isMissing(values: readonly (string | null | undefined)[]): boolean {
  return !values.some(hasText)
}

/**
 * Whether a facet can filter by a value. A value the fold calls the same as `all`, or as
 * `NO_KEY` for the key, is not one: the stored filter would read it as Any or No key.
 */
export function isFilterValue(facet: Facet, value: string): boolean {
  const key = foldText(value)
  return key !== '' && key !== 'all' && !(facet === 'key' && key === foldText(NO_KEY))
}

/** Filters that never ask about audio, for entries read without it. */
export type FiltersWithoutAudio = CatalogFilters & {
  missing: Exclude<CatalogFilters['missing'], 'audio'>
}

/** Whether the entry holds nothing for the attribute. */
function lacks(entry: CatalogEntry, attribute: MissingAttribute): boolean {
  if (attribute === 'audio') return !('hasAudio' in entry && entry.hasAudio)
  if (attribute === 'learned_on') return isMissing([entry.userTune.learned_on])
  if (attribute === 'part_structure') return isMissing([entry.tune.part_structure])
  return isMissing(facetValuesOf(entry, attribute))
}

function facetMatches(filter: string, value: string | null | undefined): boolean {
  return hasText(value) && sameText(filter, value)
}

/** The entries the filters and the query let through. Only entries read with audio take Missing Audio. */
export function filterCatalog<T extends CatalogEntry>(
  entries: T[],
  filters: T extends CatalogEntryWithAudio ? CatalogFilters : FiltersWithoutAudio,
  query = '',
): T[] {
  const needle = query.trim()
  const setFacets = FACETS.filter((facet) => filters[facet] !== 'all')
  return hideArchived(entries, filters.archived).filter((entry) => {
    const { tune, userTune } = entry
    if (filters.status !== 'all' && effectiveStatus(userTune) !== filters.status) return false
    if (filters.missing !== 'all' && !lacks(entry, filters.missing)) return false
    for (const facet of setFacets) {
      const values = facetValuesOf(entry, facet)
      if (facet === 'key' && filters.key === NO_KEY) {
        if (!isMissing(values)) return false
      } else if (!values.some((value) => facetMatches(filters[facet], value))) return false
    }
    if (!needle) return true
    const haystack = [
      tune.title,
      ...tune.alternate_titles,
      ...tune.composer_names,
      ...userTune.learned_from_names,
    ]
    return haystack.some((t) => containsText(t, needle))
  })
}

// Group the way facetMatches compares, so one option represents every spelling it matches, shown
// the way the stats breakdowns show it, so a tapped stats row names an option the sheet offers.
function distinct(facet: Facet, values: (string | null | undefined)[]): string[] {
  return groupByFold(
    values.filter((value) => value != null && isFilterValue(facet, value)),
    (value) => value,
  )
    .map(({ shown }) => shown)
    .sort(compareNames)
}

export type FacetValues = Record<Facet, string[]>

/**
 * Each facet's distinct values. The key facet leads with `NO_KEY` while some tunes have a key
 * and some do not; with no keys at all it would narrow nothing.
 */
export function facetValues(entries: CatalogEntry[]): FacetValues {
  const values = byFacet((facet) =>
    distinct(
      facet,
      entries.flatMap((e) => facetValuesOf(e, facet)),
    ),
  )
  if (values.key.length > 0 && entries.some((e) => !hasText(e.tune.key)))
    values.key = [NO_KEY, ...values.key]
  return values
}

/**
 * A facet's options and the one its set value selects. A set value the fold calls the same as an
 * option selects that option; one that matches none keeps an option of its own, so a stale filter
 * never reads as Any. No key keeps its place at the front.
 */
export function facetChoices(
  values: readonly string[],
  set: string,
): { choices: readonly string[]; selected: string } {
  if (set === 'all') return { choices: values, selected: set }
  const match = values.find((value) => sameText(value, set))
  if (match !== undefined) return { choices: values, selected: match }
  return { choices: set === NO_KEY ? [set, ...values] : [...values, set], selected: set }
}

/** Facets worth offering: those with values, minus tunings for instruments the user does not play. */
export function visibleFacets(facets: FacetValues, instruments: ReadonlySet<Instrument>): Facet[] {
  return FACETS.filter((facet) => {
    if (facets[facet].length === 0) return false
    const instrument = tuningKeyInstrument(facet)
    return instrument === undefined || instruments.has(instrument)
  })
}

/** `all` counts the catalog as stored, so the count row outlives every tune being filtered out. */
export interface CatalogCounts {
  visible: number
  total: number
  archived: number
  all: number
}

/** The one wording for a catalog count, so the bar and the filter sheet never disagree. */
export function tuneCountLabel(visible: number, total: number): string {
  if (visible !== total) return `${formatCount(visible)} of ${formatCount(total)} tunes`
  return countTunes(total)
}

/** The attributes some tune holds, in sheet order: asking for a missing one is only useful then. */
export function missingChoices(entries: CatalogEntryWithAudio[]): MissingAttribute[] {
  return MISSING_ATTRIBUTES.filter((attribute) => entries.some((entry) => !lacks(entry, attribute)))
}

/**
 * A patch that resets every hidden facet, so a change never carries a stale filter along. A
 * missing tuning for an instrument the musician does not play is hidden the same way.
 */
export function hiddenResets(
  visible: readonly Facet[],
  missing: CatalogFilters['missing'] = 'all',
): Partial<CatalogFilters> {
  const resets: Partial<CatalogFilters> = {}
  if (isTuningKey(missing) && !visible.includes(missing)) resets.missing = 'all'
  for (const facet of FACETS) {
    if (!visible.includes(facet)) resets[facet] = 'all'
  }
  return resets
}

/**
 * Facets with their own control on the filter row, which matches the Apple apps:
 * Status, Key, then Filters. The sheet holds them too, but they never show as tokens.
 */
export const ROW_FACETS: readonly Facet[] = ['key']

/** How many filters are set, Status and Key included: the badge on the Filters button and the gate on Reset. */
export function setFilterCount(filters: CatalogFilters, visible: readonly Facet[]): number {
  const facets = visible.filter((facet) => filters[facet] !== 'all').length
  return (
    (filters.status !== 'all' ? 1 : 0) +
    facets +
    (filters.archived ? 1 : 0) +
    (filters.missing !== 'all' ? 1 : 0)
  )
}

/** A patch that clears every filter the sheet holds and nothing else. */
export function sheetResets(visible: readonly Facet[]): Partial<CatalogFilters> {
  const patch: Partial<CatalogFilters> = {
    status: 'all',
    archived: false,
    missing: 'all',
  }
  for (const facet of visible) patch[facet] = 'all'
  return patch
}

/** The Missing choices, plus a set attribute no tune holds any more, like a stale facet value. */
export function missingFilterChoices(
  offered: readonly MissingAttribute[],
  set: CatalogFilters['missing'],
): readonly MissingAttribute[] {
  return set === 'all' || offered.includes(set) ? offered : [...offered, set]
}

/** Whether the filter row, and the phone bar's Filters button, show. */
export function catalogFiltersShown(
  ready: boolean,
  counts: CatalogCounts,
  setCount: number,
): boolean {
  return ready && (counts.all > 0 || setCount > 0)
}
