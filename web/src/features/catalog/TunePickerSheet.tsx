import { useMemo } from 'react'
import type { Instrument } from '../../api/vocabulary'
import type { CatalogEntry } from '../../db/types'
import { ChosenMark } from '../../ui/ChosenMark'
import { PickerSheet, type PickerSubmit } from '../../ui/PickerSheet'
import { PickGlyph } from '../../ui/PickGlyph'
import { useInstruments } from '../settings/useInstruments'
import { AddTypedTitle } from './AddTypedTitle'
import { pickRowName, SEARCH_TUNES, TUNE_LIST } from './catalogCopy'
import { enterAction } from './searchIntent'
import { listCatalog } from './tuneMatches'
import { TuneRowView } from './TuneRow'
import type { TuneMatches } from './useTuneMatches'

// A row shows no tunings until the settings row is read, rather than the results waiting on it.
const NO_INSTRUMENTS: ReadonlySet<Instrument> = new Set()

/** How many tunes one visit to the picker takes. */
export type TunePickerSelection =
  | {
      /** A pick or a new tune closes the sheet. */
      mode: 'single'
      /** The tune id of the current choice, whose row shows the chosen mark. */
      chosenTuneId?: string | null
      /**
       * Above the search while a tune is chosen: a row under the sheet's title whose button
       * clears the choice and closes.
       */
      clear?: { label: string; onPress: () => void }
    }
  | {
      /**
       * The sheet stays open and the search keeps focus, so several go in one visit. A taken
       * tune stays in the results with a check; what a press on it does is the caller's.
       */
      mode: 'multiple'
      /** The user tune ids already taken. */
      taken: ReadonlySet<string>
    }

/**
 * The one sheet that searches the catalog for a tune: the field, the whole catalog A to Z until
 * something is typed, then every match, and the row that adds the typed title
 * as a tune. Picks apply at once, so Done alone closes it.
 */
export function TunePickerSheet({
  title,
  isOpen,
  onOpenChange,
  onClosed,
  selection,
  search,
  onPick,
  onCreate,
  rowName,
  emptyHint,
  error,
}: {
  title: string
  isOpen: boolean
  onOpenChange: (open: boolean) => void
  /** Once the sheet has finished animating away. */
  onClosed?: () => void
  selection: TunePickerSelection
  /**
   * The caller's query and its reading of it, so the caller can reset the query and pause the
   * catalog read while the sheet is closed.
   */
  search: { query: string; setQuery: (query: string) => void; matches: TuneMatches }
  onPick: (entry: CatalogEntry) => void
  onCreate: (title: string) => void
  /** The name of a row by what a press does, such as "Add Forked Deer" or "Remove Forked Deer". */
  rowName: (title: string, taken: boolean) => string
  /** Shown in place of the list while the query is blank and the catalog holds no tune. */
  emptyHint?: string
  error?: string | null
}) {
  const instruments = useInstruments() ?? NO_INSTRUMENTS
  const { query, setQuery } = search
  const { entries, matches, outcome } = search.matches
  const idle = !query.trim()
  const multiple = selection.mode === 'multiple'
  const taken = multiple ? selection.taken : undefined
  const chosenTuneId = multiple ? undefined : selection.chosenTuneId
  // A blank query lists the whole catalog; a typed one, every match. Either can run long, so the
  // rows are windowed.
  const shown = useMemo(
    () => (idle ? (entries ? listCatalog(entries) : []) : matches),
    [idle, entries, matches],
  )
  const isTaken = (entry: CatalogEntry) => taken?.has(entry.userTune.id) ?? false

  const submit = (): PickerSubmit => {
    if (!entries) return 'nothing'
    // Every match counts, the taken ones included, so Enter never creates a tune whose title
    // already exists.
    const action = enterAction(query, matches, outcome)
    if (action.kind === 'open') {
      // Enter only picks: a lone taken match stays taken.
      const entry = matches.find((match) => match.tune.id === action.tuneId)
      if (entry && !isTaken(entry)) {
        onPick(entry)
        return 'picked'
      }
      return 'nothing'
    }
    if (action.kind === 'create') {
      onCreate(action.title)
      return 'created'
    }
    return 'dismissKeyboard'
  }

  return (
    <PickerSheet
      title={title}
      isOpen={isOpen}
      onOpenChange={onOpenChange}
      onClosed={onClosed}
      selection={
        selection.mode === 'multiple'
          ? { mode: 'multiple' }
          : { mode: 'single', clear: selection.clear }
      }
      search={{ label: SEARCH_TUNES, query, setQuery, onSubmit: submit }}
      list={{
        // The catalog and a search's matches each get their own list, so typing never carries the
        // catalog's scroll position or row measurements into the matches.
        key: idle ? 'catalog' : 'matches',
        label: TUNE_LIST,
        onAction: (key) => {
          const entry = shown.find((match) => match.userTune.id === key)
          if (entry) onPick(entry)
        },
      }}
      hasRows={shown.length > 0}
      loaded={entries !== undefined}
      emptyHint={emptyHint}
      error={error}
      footer={(finishCreate) =>
        !idle && (
          <AddTypedTitle
            outcome={outcome}
            onCreate={(typed) => {
              onCreate(typed)
              finishCreate()
            }}
          />
        )
      }
      rows={shown.map((entry) => {
        const inList = isTaken(entry)
        const chosen = entry.tune.id === chosenTuneId
        return (
          <TuneRowView
            key={entry.userTune.id}
            id={entry.userTune.id}
            entry={entry}
            instruments={instruments}
            end={multiple ? <PickGlyph added={inList} /> : chosen ? <ChosenMark /> : null}
            chosen={chosen}
            showsStatus={!multiple}
            name={pickRowName(
              rowName(entry.tune.title, inList),
              entry.userTune.archived_at !== null,
            )}
          />
        )
      })}
    />
  )
}
