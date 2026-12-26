import { ANY } from '../../ui/filterCopy'
import { UNKNOWN_KEY } from '../../ui/keyName'
import type { Instrument } from '../../api/vocabulary'
import { tuningKeyInstrument, withInstrumentLabel, type TuningKey } from '../../domain/instruments'
import {
  FACET_LABELS,
  missingLabel,
  NO_KEY,
  ROW_FACETS,
  setFilterCount,
  sheetResets,
  type CatalogFilters,
  type Facet,
} from './filters'
import { formatCount } from '../../text/format'

/** Wording shared by the filter sheet, the filter bar's pills, and the tests that query them. */
export const MISSING_LABEL = 'Missing'
export const ARCHIVED_SHOWN = 'Archived shown'
/** A time signature capsule's name for its field, shorter than the field's own label. */
export const TIME_SIGNATURE_TOKEN = 'Time'

/** A facet value as a musician reads it: the no-key filter is named in words. */
function facetValueLabel(facet: Facet, value: string): string {
  return facet === 'key' && value === NO_KEY ? UNKNOWN_KEY : value
}

/** A filter control's label: "Key: Any", "Type: reel". */
export function facetControlLabel(facet: Exclude<Facet, TuningKey>, value: string): string {
  return `${FACET_LABELS[facet]}: ${value === 'all' ? ANY : facetValueLabel(facet, value)}`
}

// A tuning names its instrument, since two instruments can share a tuning's name; a composer
// or learned from names its field, since one person can be both; and a time signature names
// its field, since a value such as "other" says nothing alone.
function tokenLabel(facet: Facet, value: string, played: ReadonlySet<Instrument>): string {
  const instrument = tuningKeyInstrument(facet)
  if (instrument) return withInstrumentLabel(instrument, value, played)
  if (facet === 'composer' || facet === 'learned_from') return `${FACET_LABELS[facet]}: ${value}`
  if (facet === 'time_signature') return `${TIME_SIGNATURE_TOKEN}: ${value}`
  return facetValueLabel(facet, value)
}

/** A set sheet filter as its removable capsule reads, and the patch that removes it. */
export interface FilterToken {
  key: string
  label: string
  patch: Partial<CatalogFilters>
}

/** Every set sheet filter, in sheet order. Status and the row's facets show on their own control instead. */
function filterTokens(
  filters: CatalogFilters,
  visible: readonly Facet[],
  played: ReadonlySet<Instrument>,
): FilterToken[] {
  const tokens: FilterToken[] = visible
    .filter((facet) => !ROW_FACETS.includes(facet) && filters[facet] !== 'all')
    .map((facet) => ({
      key: facet,
      label: tokenLabel(facet, filters[facet], played),
      patch: { [facet]: 'all' },
    }))
  if (filters.archived)
    tokens.push({ key: 'archived', label: ARCHIVED_SHOWN, patch: { archived: false } })
  if (filters.missing !== 'all')
    tokens.push({
      key: 'missing',
      label: `${MISSING_LABEL} ${missingLabel(filters.missing, played)}`,
      patch: { missing: 'all' },
    })
  return tokens
}

/** The archived count under Show archived: "2 archived tunes". */
export function archivedCountLabel(count: number): string {
  return `${formatCount(count)} archived ${count === 1 ? 'tune' : 'tunes'}`
}

/** The sheet's side of a screen's filters, from the one list of facets the screen shows itself. */
export interface SheetFilters {
  /** Every visible facet the sheet lists, Key first. */
  facets: Facet[]
  /** How many filters are set, Status and Key included: the Filters count and the gate on Reset. */
  count: number
  tokens: FilterToken[]
  /** The patch Reset writes. */
  reset: Partial<CatalogFilters>
  /** The instruments the musician plays, which decide what a banjo is called. */
  played: ReadonlySet<Instrument>
}

/** @param played The instruments the musician plays, which decide what a banjo is called. */
export function sheetFilters(
  filters: CatalogFilters,
  visible: readonly Facet[],
  played: ReadonlySet<Instrument>,
): SheetFilters {
  return {
    facets: [...visible],
    count: setFilterCount(filters, visible),
    tokens: filterTokens(filters, visible, played),
    reset: sheetResets(visible),
    played,
  }
}
