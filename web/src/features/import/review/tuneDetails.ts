import type { Instrument, TuneStatus } from '../../../api/vocabulary'
import { STATUS_LABELS } from '../../../constants'
import type { CatalogEntry } from '../../../db/types'
import { tuningDisplay, tuningInstruments, type TuningsMap } from '../../../domain/instruments'
import { countRecordings } from '../../../text/format'
import { ARCHIVED } from '../../tune/archiveLabels'
import { keyModeLabel, keyRowText } from '../../tune/keyMode'
import type { FoundTune } from '../foundTune'
import { learnedFromText } from '../importCopy'
import { tuningsMapOf } from './planImport'

const joined = (parts: readonly (string | null | undefined)[]) =>
  parts.filter((part) => part).join(' · ')

/** Each tuning, with its instrument's name when it can be for more than one. */
function tuningTexts(tunings: TuningsMap, played: ReadonlySet<Instrument>): (string | null)[] {
  return tuningInstruments(new Set(), { tunings }).map((instrument) => {
    const isOnlyPlayed = played.size === 1 && played.has(instrument)
    return tuningDisplay(instrument, tunings, isOnlyPlayed ? undefined : { namedFor: played })
  })
}

const learnedFrom = (names: readonly string[]) => (names.length > 0 ? learnedFromText(names) : null)

const keyText = (key: string | null | undefined, modes: readonly string[]) =>
  keyRowText(key, modes[0])?.text

/** The key and mode for a narrow column, or the mode in full when there is no key. */
export const shortKeyText = ({ key, modes }: FoundTune) =>
  key ? `${key}${keyModeLabel(key, modes[0]).suffix}` : (keyText(key, modes) ?? null)

/** One line about a found tune, for a row that shows its key and status itself. */
export function otherDetails(tune: FoundTune, played: ReadonlySet<Instrument>): string {
  return joined([
    ...tuningTexts(tuningsMapOf(tune), played),
    tune.looseTuning?.trim(),
    learnedFrom(tune.learnedFromNames),
    tune.performer,
  ])
}

/** One line about a found tune. `status` is left out where it makes no difference. */
export function foundDetails(
  tune: FoundTune,
  played: ReadonlySet<Instrument>,
  status: TuneStatus | null,
): string {
  return joined([
    keyText(tune.key, tune.modes),
    status && STATUS_LABELS[status],
    otherDetails(tune, played),
  ])
}

/** One line about a catalog tune, to compare it with a found one. */
export function catalogDetails(
  { tune, userTune }: CatalogEntry,
  recordings: number,
  played: ReadonlySet<Instrument>,
): string {
  const { status } = userTune
  return joined([
    keyText(tune.key, tune.modes),
    ...tuningTexts(tune.tunings, played),
    learnedFrom(userTune.learned_from_names),
    Object.hasOwn(STATUS_LABELS, status) ? STATUS_LABELS[status as TuneStatus] : null,
    userTune.archived_at ? ARCHIVED : null,
    recordings > 0 ? countRecordings(recordings) : null,
  ])
}
