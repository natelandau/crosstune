import { INSTRUMENTS, type Instrument } from '../../../api/vocabulary'
import type { TuneInput, UserTuneInput } from '../../../commands/tunes'
import { defined } from '../../../commands/write'
import type { CatalogEntry } from '../../../db/types'
import { setTuning, tuningEntry } from '../../../domain/instruments'
import { sameText } from '../../../text/fold'
import { sameList } from '../../../text/lists'
import { detectProvider } from '../../links/detect'
import { normalizeUrl } from '../../links/normalizeUrl'
import type { FoundLink, FoundTune } from '../foundTune'
import { isEmptyValue, type RowToWrite } from './reviewModel'

/** What a merge adds to a catalog tune. A field that the merge leaves alone is not in it. */
export interface MergeChange {
  /** The tune's filled fields. `tunings` is the whole map to store, capos included. */
  tune: Partial<TuneInput>
  userTune: Partial<UserTuneInput>
  /** The instruments whose tuning is filled, some with the capo that belongs to it. */
  tuningInstruments: Instrument[]
  /** The instruments that get a capo and no tuning. */
  capoInstruments: Instrument[]
  /** The links that the tune does not have, in order. */
  links: FoundLink[]
  /** True when the tune is archived, so the merge brings it back to the catalog. */
  restoresFromArchive: boolean
}

const FILLED_ALONE = [
  'genre',
  'tuneType',
  'timeSignature',
  'partStructure',
  'composerNames',
  'learnedFromNames',
  'learnedOn',
  'notes',
] as const satisfies readonly (keyof FoundTune)[]

type FilledAlone = (typeof FILLED_ALONE)[number]
type FilledFields = Partial<
  Pick<FoundTune, FilledAlone | 'alternateTitles' | 'key' | 'modes' | 'tunings' | 'capos'>
>

/** The values a merge compares with, from a catalog tune or from an earlier row. */
type CurrentValues = Record<FilledAlone, string | readonly string[] | null | undefined> & {
  title: string
  alternateTitles: readonly string[]
  key: string | null | undefined
  modes: readonly string[]
  tunings: Partial<Record<Instrument, string | null>>
  capos: Partial<Record<Instrument, number | null>>
}

function copyField<K extends FilledAlone>(to: FilledFields, from: FoundTune, field: K): void {
  to[field] = from[field]
}

/** The key and mode of a row belong together, so one is filled only when the other agrees. */
function filledKeyAndModes(
  current: CurrentValues,
  { key, modes }: FoundTune,
): Pick<FilledFields, 'key' | 'modes'> {
  const fillsKey =
    isEmptyValue(current.key) &&
    !isEmptyValue(key) &&
    (isEmptyValue(current.modes) || sameList<string>(current.modes, modes))
  const fillsModes =
    isEmptyValue(current.modes) &&
    !isEmptyValue(modes) &&
    (isEmptyValue(current.key) || current.key === key)
  return { ...(fillsKey && { key }), ...(fillsModes && { modes }) }
}

/** The fields of the tune that fill an empty value. `tunings` and `capos` hold only filled ones. */
function filledFields(current: CurrentValues, tune: FoundTune): FilledFields {
  const filled: FilledFields = filledKeyAndModes(current, tune)
  for (const field of FILLED_ALONE) {
    if (isEmptyValue(current[field]) && !isEmptyValue(tune[field])) copyField(filled, tune, field)
  }

  const alternateTitles = tune.alternateTitles.filter((title) => !sameText(title, current.title))
  if (isEmptyValue(current.alternateTitles) && !isEmptyValue(alternateTitles)) {
    filled.alternateTitles = alternateTitles
  }

  const tunings: FoundTune['tunings'] = {}
  const capos: FoundTune['capos'] = {}
  for (const instrument of INSTRUMENTS) {
    if (!isEmptyValue(current.tunings[instrument])) continue
    const tuning = tune.tunings[instrument]
    if (tuning !== undefined && !isEmptyValue(tuning)) tunings[instrument] = tuning
    // A capo belongs to its tuning, so it never joins a tuning or a capo that was there before.
    const capo = tune.capos[instrument]
    if (capo !== undefined && (current.capos[instrument] ?? null) === null) capos[instrument] = capo
  }
  if (Object.keys(tunings).length > 0) filled.tunings = tunings
  if (Object.keys(capos).length > 0) filled.capos = capos
  return filled
}

/** One string for each link, equal for two links to the same recording. */
function linkIdentity(url: string): string {
  const { provider, provider_ref } = detectProvider(url)
  return provider_ref === null ? normalizeUrl(url, provider, null) : `${provider} ${provider_ref}`
}

/**
 * The links to add to a tune that already has some: each one it does not have, once. Two
 * addresses of the same recording on one service are the same link, and so are two that the API
 * stores as one.
 */
export function missingLinks<Link extends { url: string }>(
  current: readonly { url: string }[],
  links: readonly Link[],
): Link[] {
  const identities = new Set(current.map(({ url }) => linkIdentity(url)))
  return links.filter(({ url }) => {
    const identity = linkIdentity(url)
    if (identities.has(identity)) return false
    identities.add(identity)
    return true
  })
}

/**
 * Work out what a merge into a catalog tune adds, to describe it before Add and to write it at
 * Add. It never changes a filled value, a status, or a title. A tuning with no instrument is
 * left out, so settle the tunings first. `existingLinks` holds the tune's links that are not
 * deleted.
 *
 * Merges into one tune apply in the order of the rows, each to the result of the one before.
 * So read the tune again before each one, or use `mergeChanges` to describe them all.
 */
export function mergeAdds(
  existing: CatalogEntry,
  existingLinks: readonly { url: string }[],
  tune: FoundTune,
): MergeChange {
  const { tune: stored, userTune } = existing
  const entries = INSTRUMENTS.map(
    (instrument) => [instrument, tuningEntry(stored.tunings, instrument)] as const,
  )
  const filled = filledFields(
    {
      title: stored.title,
      alternateTitles: stored.alternate_titles,
      key: stored.key,
      modes: stored.modes,
      tunings: Object.fromEntries(entries.map(([instrument, { tuning }]) => [instrument, tuning])),
      capos: Object.fromEntries(entries.map(([instrument, { capo }]) => [instrument, capo])),
      genre: stored.genre,
      tuneType: stored.tune_type,
      timeSignature: stored.time_signature,
      partStructure: stored.part_structure,
      composerNames: stored.composer_names,
      learnedFromNames: userTune.learned_from_names,
      learnedOn: userTune.learned_on,
      notes: userTune.notes,
    },
    tune,
  )
  const { tunings = {}, capos = {} } = filled
  const tuningInstruments = INSTRUMENTS.filter((instrument) => instrument in tunings)
  const capoInstruments = INSTRUMENTS.filter(
    (instrument) => instrument in capos && !(instrument in tunings),
  )
  const filledInstruments = [...tuningInstruments, ...capoInstruments]

  return {
    tune: defined<TuneInput>({
      alternate_titles: filled.alternateTitles,
      key: filled.key,
      modes: filled.modes,
      genre: filled.genre,
      tune_type: filled.tuneType,
      time_signature: filled.timeSignature,
      part_structure: filled.partStructure,
      composer_names: filled.composerNames,
      tunings:
        filledInstruments.length === 0
          ? undefined
          : filledInstruments.reduce(
              (map, instrument) =>
                setTuning(map, instrument, {
                  tuning: tunings[instrument],
                  capo: capos[instrument],
                }),
              stored.tunings,
            ),
    }),
    userTune: defined<UserTuneInput>({
      learned_from_names: filled.learnedFromNames,
      learned_on: filled.learnedOn,
      notes: filled.notes,
    }),
    tuningInstruments,
    capoInstruments,
    links: missingLinks(existingLinks, tune.links),
    restoresFromArchive: Boolean(userTune.archived_at),
  }
}

/**
 * What each merge into the catalog adds, by the key of its row, in the order that Add writes
 * them. A second merge into one tune is described against the result of the first. `linksOf`
 * gives the links that a tune has now.
 */
export function mergeChanges(
  rows: readonly RowToWrite[],
  linksOf: (entry: CatalogEntry) => readonly { url: string }[],
): Map<string, MergeChange> {
  const merged = new Map<string, { entry: CatalogEntry; links: readonly { url: string }[] }>()
  const changes = new Map<string, MergeChange>()
  for (const { key, tune, mergeInto } of rows) {
    if (!mergeInto) continue
    const { id } = mergeInto.userTune
    const { entry, links } = merged.get(id) ?? { entry: mergeInto, links: linksOf(mergeInto) }
    const change = mergeAdds(entry, links, tune)
    changes.set(key, change)
    merged.set(id, {
      entry: {
        tune: { ...entry.tune, ...change.tune },
        userTune: { ...entry.userTune, ...change.userTune, archived_at: null },
      },
      links: [...links, ...change.links],
    })
  }
  return changes
}

/** True when each row gave one link and the tune they merge into gets the two. */
export function hasBothLinks(earlier: FoundTune, later: FoundTune): boolean {
  return (
    earlier.links.length === 1 &&
    later.links.length === 1 &&
    missingLinks(earlier.links, later.links).length === 1
  )
}

/** Merge a row's tune into the tune of an earlier row, by the rules of `mergeAdds`. */
export function mergeFoundTunes(earlier: FoundTune, later: FoundTune): FoundTune {
  const filled = filledFields(earlier, later)
  return {
    ...earlier,
    ...filled,
    tunings: { ...earlier.tunings, ...filled.tunings },
    capos: { ...earlier.capos, ...filled.capos },
    looseTuning: isEmptyValue(earlier.looseTuning) ? later.looseTuning : earlier.looseTuning,
    status: earlier.status ?? later.status,
    performer: isEmptyValue(earlier.performer) ? later.performer : earlier.performer,
    links: [...earlier.links, ...missingLinks(earlier.links, later.links)],
    notImported: [...earlier.notImported, ...later.notImported],
  }
}
