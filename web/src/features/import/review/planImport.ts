import { INSTRUMENTS, type Instrument, type TuneStatus } from '../../../api/vocabulary'
import type { LinkInput } from '../../../commands/links'
import { setTuning, type TuningsMap } from '../../../domain/instruments'
import { blankToNull } from '../../../text/blank'
import { detectProvider } from '../../links/detect'
import type { FoundTune } from '../foundTune'
import type { PlannedTune } from '../importTunes'
import { mergeChanges } from './merge'
import { isEmptyValue, type RowToWrite } from './reviewModel'

/** The instruments that a new tune gets a tuning or a capo for. */
const filledInstruments = ({ tunings, capos }: FoundTune) =>
  INSTRUMENTS.filter(
    (instrument) => !isEmptyValue(tunings[instrument]) || capos[instrument] !== undefined,
  )

/** The tunings and capos of a found tune, in the shape that a tune stores. */
export function tuningsMapOf(tune: FoundTune): TuningsMap {
  return filledInstruments(tune).reduce<TuningsMap>(
    (tunings, instrument) =>
      setTuning(tunings, instrument, {
        tuning: blankToNull(tune.tunings[instrument] ?? ''),
        capo: tune.capos[instrument],
      }),
    {},
  )
}

const linksToSave = ({ links }: FoundTune): LinkInput[] =>
  links.map(({ url, title }) => ({ url, title, ...detectProvider(url) }))

function newTune(
  { key: row, tune, ownTitles }: RowToWrite,
  defaultStatus: TuneStatus,
): PlannedTune {
  return {
    row,
    kind: 'new',
    ownTitles,
    tune: {
      title: tune.title,
      alternate_titles: tune.alternateTitles,
      key: tune.key,
      modes: tune.modes,
      tunings: tuningsMapOf(tune),
      genre: blankToNull(tune.genre ?? ''),
      tune_type: blankToNull(tune.tuneType ?? ''),
      time_signature: tune.timeSignature,
      part_structure: tune.partStructure,
      composer_names: tune.composerNames,
    },
    userTune: {
      status: tune.status ?? defaultStatus,
      learned_from_names: tune.learnedFromNames,
      learned_on: tune.learnedOn,
      notes: tune.notes,
    },
    links: linksToSave(tune),
  }
}

/**
 * Turn the final rows of a review into what Add writes, and find the instruments whose tunings
 * or capos it saves. `defaultStatus` is for the tunes whose source gave no status.
 */
export function planImport(
  rows: readonly RowToWrite[],
  defaultStatus: TuneStatus,
): { tunes: PlannedTune[]; turnOn: Instrument[] } {
  const turnOn = new Set<Instrument>()
  // Only the tunings and capos matter here, so the links the tunes have now are left out.
  const changes = mergeChanges(rows, () => [])
  const tunes = rows.map((row): PlannedTune => {
    const { key, tune, mergeInto } = row
    const change = changes.get(key)
    const saved = change
      ? [...change.tuningInstruments, ...change.capoInstruments]
      : filledInstruments(tune)
    for (const instrument of saved) turnOn.add(instrument)
    return mergeInto
      ? {
          row: key,
          kind: 'merge',
          userTuneId: mergeInto.userTune.id,
          found: tune,
          links: linksToSave(tune),
        }
      : newTune(row, defaultStatus)
  })
  return { tunes, turnOn: INSTRUMENTS.filter((instrument) => turnOn.has(instrument)) }
}
