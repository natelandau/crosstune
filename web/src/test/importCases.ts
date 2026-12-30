import type { Instrument, Mode, TimeSignature, TuneStatus } from '../api/vocabulary'
import type { CatalogEntry } from '../db/types'
import { tuneRow, userTuneRow } from './rows'
import { foundTune, type FoundTune } from '../features/import/foundTune'

/** A tune as the shared cases write it, a row of a review or a tune of the catalog. */
export interface TuneCase {
  title: string
  alternate_titles?: string[]
  key?: string | null
  modes?: string[]
  tuning?: string | null
  status?: string | null
  genre?: string | null
  tune_type?: string | null
  time_signature?: string | null
  part_structure?: string | null
  composer_names?: string[]
  learned_from_names?: string[]
  learned_on?: string | null
  notes?: string | null
  performer?: string | null
  links?: string[]
  not_imported?: string[]
}

export interface RowCase extends TuneCase {
  tunings?: Partial<Record<Instrument, string>>
  capos?: Partial<Record<Instrument, number>>
}

export interface CatalogCase extends TuneCase {
  archived: boolean
  tunings?: Partial<Record<Instrument, { tuning?: string; capo?: number }>>
}

export function foundTuneFrom(row: RowCase): FoundTune {
  return foundTune(row.title, {
    alternateTitles: row.alternate_titles ?? [],
    key: row.key ?? null,
    modes: (row.modes ?? []) as Mode[],
    tunings: row.tunings ?? {},
    capos: row.capos ?? {},
    looseTuning: row.tuning ?? null,
    status: (row.status ?? null) as TuneStatus | null,
    genre: row.genre ?? null,
    tuneType: row.tune_type ?? null,
    timeSignature: (row.time_signature ?? null) as TimeSignature | null,
    partStructure: row.part_structure ?? null,
    composerNames: row.composer_names ?? [],
    learnedFromNames: row.learned_from_names ?? [],
    learnedOn: row.learned_on ?? null,
    notes: row.notes ?? null,
    performer: row.performer ?? null,
    links: (row.links ?? []).map((url) => ({ url, title: null })),
    notImported: row.not_imported ?? [],
  })
}

export function catalogEntryFrom(id: string, tune: CatalogCase): CatalogEntry {
  return {
    tune: tuneRow(`tune-${id}`, tune.title, {
      alternate_titles: tune.alternate_titles ?? [],
      key: tune.key ?? null,
      modes: tune.modes ?? [],
      tunings: tune.tunings ?? {},
      genre: tune.genre ?? null,
      tune_type: tune.tune_type ?? null,
      time_signature: tune.time_signature ?? null,
      part_structure: tune.part_structure ?? null,
      composer_names: tune.composer_names ?? [],
    }),
    userTune: userTuneRow(id, `tune-${id}`, {
      status: tune.status ?? 'known',
      learned_from_names: tune.learned_from_names ?? [],
      learned_on: tune.learned_on ?? null,
      notes: tune.notes ?? null,
      archived_at: tune.archived ? '2026-01-02T00:00:00.000Z' : null,
    }),
  }
}
