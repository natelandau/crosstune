import { Piano, Tags, type LucideIcon } from 'lucide-react'
import { useId, useState, type ReactNode } from 'react'
// eslint-disable-next-line no-restricted-imports -- Chart blocks
import { Button as AriaButton } from 'react-aria-components'
import { FACET_LABELS, isFilterValue, type CatalogFilters, type Facet } from '../../catalog/filters'
import { ErrorLine } from '../../../ui/ErrorLine'
import { KeyPill } from '../../../ui/KeyPill'
import { pitchClass } from '../../../ui/keyColor'
import { breakdownGroups, valueFilter } from '../breakdowns'
import { KEYS_HEADER, keysHeadline, SHOW_ALL, SHOW_LESS, TODAY, valueLabel } from '../copy'
import type { Breakdowns as BreakdownsData, KeyRow } from '../types'
import { keyModeLabel } from '../../tune/keyMode'
import { PRESS } from './press'
import { RankedRow } from './RankedRow'
import { StatsCard } from './StatsCard'

/** How many rows a breakdown shows before Show all. */
const VISIBLE = 6

/** The bar of a breakdown that has no data color of its own. */
const NEUTRAL_BAR = 'var(--text-secondary)'

/** Facets the stats page lists but never opens, since their rows are not catalog filters there. */
const READ_ONLY_FACETS: readonly Facet[] = ['time_signature', 'learned_from']

type OnFilter = (patch: Partial<CatalogFilters>, header: string) => void

interface BreakdownRow {
  /** Unique within the breakdown. */
  id: string
  /** The value as the row names it: `Irish`, `D`, `A dorian`. */
  name: string
  /** The value as assistive technology reads it: `Irish`, `D major`, `A dorian`. */
  spoken: string
  count: number
  /** A key chip; none for a plain value, whose name shows instead. */
  mark?: ReactNode
  barColor: string
  /** Opens the catalog filtered to the row; none for a row that only reads. */
  onOpen?: () => void
}

/** A key's bar in its key color, or neutral for text that is not a key. */
function keyBarColor(key: string): string {
  const pitch = pitchClass(key)
  return pitch === null ? NEUTRAL_BAR : `var(--key-${pitch}-selected-background)`
}

/**
 * One Keys row per key and mode a tune holds, most tunes first: the chip abbreviated as the
 * catalog shows it ("A dor"), the name in full ("D", "A dorian"). A row opens the catalog
 * filtered to its key and mode when both are catalog filter values.
 */
function keyModeRows(
  rows: readonly KeyRow[],
  onFilter: (patch: Partial<CatalogFilters>) => void,
): BreakdownRow[] {
  return rows
    .flatMap(({ key, modes }) =>
      modes.map(({ value: mode, count }) => {
        const { suffix, spoken } = keyModeLabel(key, mode)
        return {
          id: `${key}\u0000${mode}`,
          // A mode the chip leaves unabbreviated, as major, is left out of the name too: "D".
          name: suffix === '' ? key : spoken,
          spoken,
          count,
          mark: <KeyPill value={key} suffix={suffix} compact />,
          barColor: keyBarColor(key),
          onOpen:
            isFilterValue('key', key) && isFilterValue('mode', mode)
              ? () => onFilter({ key, mode })
              : undefined,
        }
      }),
    )
    .sort((a, b) => b.count - a.count)
}

/**
 * Keys, then one card per other breakdown the catalog uses, each describing today's catalog in
 * every period. A row that is a catalog filter opens the catalog with only that filter. A filter
 * that could not be saved reports under the card it was tapped in.
 */
export function Breakdowns({
  breakdowns,
  onFilter,
  filterError,
}: {
  breakdowns: BreakdownsData
  onFilter: OnFilter
  filterError: (header: string) => string | null
}) {
  const keys = keyModeRows(breakdowns.key, (patch) => onFilter(patch, KEYS_HEADER))
  const topKey = keys[0]
  return (
    <>
      {topKey && (
        <Breakdown
          icon={Piano}
          title={KEYS_HEADER}
          headline={keysHeadline(topKey.name)}
          rows={keys}
          error={filterError(KEYS_HEADER)}
        />
      )}
      {breakdownGroups(breakdowns).map(({ values, facet }) => {
        const header = FACET_LABELS[facet]
        if (values.length === 0) return null
        const opens = !READ_ONLY_FACETS.includes(facet)
        return (
          <Breakdown
            key={header}
            icon={Tags}
            title={header}
            rows={values.map(({ value, count }) => {
              const patch = opens ? valueFilter(facet, value) : null
              return {
                id: value,
                name: value,
                spoken: value,
                count,
                barColor: NEUTRAL_BAR,
                onOpen: patch ? () => onFilter(patch, header) : undefined,
              }
            })}
            error={filterError(header)}
          />
        )
      })}
    </>
  )
}

/**
 * One breakdown as a card of ranked rows. Past six rows the rest wait behind Show all, which
 * expands the card in place and becomes Show less.
 */
function Breakdown({
  icon,
  title,
  headline,
  rows,
  error,
}: {
  icon: LucideIcon
  title: string
  headline?: string
  rows: readonly BreakdownRow[]
  error: string | null
}) {
  const [expanded, setExpanded] = useState(false)
  const listId = useId()
  const shown = expanded ? rows : rows.slice(0, VISIBLE)
  const top = rows[0]?.count ?? 0
  return (
    <StatsCard icon={icon} color="neutral" title={title} headline={headline} secondary={TODAY}>
      <ul id={listId} className="-mx-2 flex flex-col">
        {shown.map(({ id, name, spoken, count, mark, barColor, onOpen }) => (
          <RankedRow
            key={id}
            mark={mark}
            name={name}
            value={count.toLocaleString('en-US')}
            fraction={count / top}
            barColor={barColor}
            action={onOpen && { label: valueLabel(spoken, count), onPress: onOpen }}
            label={valueLabel(spoken, count)}
          />
        ))}
      </ul>
      {rows.length > VISIBLE && (
        <AriaButton
          aria-expanded={expanded}
          aria-controls={listId}
          onPress={() => setExpanded((open) => !open)}
          className={`t-body text-primary flex min-h-(--target) items-center self-start px-2 ${PRESS}`}
        >
          {expanded ? SHOW_LESS : SHOW_ALL}
        </AriaButton>
      )}
      <ErrorLine error={error} place="inline" />
    </StatsCard>
  )
}
