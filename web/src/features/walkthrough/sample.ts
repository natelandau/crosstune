import type { Mode, Provider, TuneStatus } from '../../api/vocabulary'
import { INSTRUMENT_LABELS, STATUS_LABELS } from '../../constants'
import { KEY } from '../../ui/keyName'
import { STATUS_SCOPE } from '../catalog/scope'
import { DETAIL_LABELS } from '../tune/detailFields'
import { TUNING_HEADER } from '../tune/tuneFormCopy'
import { YOUR_RECORDING } from './walkthroughCopy'

/** One tune in the walkthrough's sample list, drawn as the catalog's rows draw a tune. */
export interface SampleTune {
  name: string
  key: string
  mode: Mode
  status: TuneStatus
  violinTuning: string | null
}

/** How far the filter chips have narrowed the sample list, one chip per step, in order. */
const FILTER_STEPS = ['all', 'keyD', 'violinADAE', 'learning'] as const
export type FilterStep = (typeof FILTER_STEPS)[number]

/** One filter a sample chip turns on: which tunes it keeps, and how its chip reads once on. */
type SampleFilter =
  | { kind: 'key'; key: string }
  | { kind: 'violinTuning'; tuning: string }
  | { kind: 'status'; status: TuneStatus }

/** A filter chip over the sample list. A chip with no filter stays at rest. */
interface SampleFilterChip {
  label: string
  filter: SampleFilter | null
  turnsOnAt: FilterStep | null
}

/** The tune the walkthrough follows from the list into the card. */
export const FEATURED_TUNE: SampleTune = {
  name: 'Forked Deer',
  key: 'D',
  mode: 'major',
  status: 'learning',
  violinTuning: 'ADAE',
}

const FEATURED_TYPE = 'Reel'

/** The card's line under the followed tune's name: its type and its violin tuning. */
export const FEATURED_DETAILS = [
  FEATURED_TYPE,
  FEATURED_TUNE.violinTuning && `${INSTRUMENT_LABELS.violin} ${FEATURED_TUNE.violinTuning}`,
]
  .filter(Boolean)
  .join(' · ')

/** A linked performance on the followed tune's card, named by its service as a link row names it. */
interface SampleLink {
  title: string
  provider: Provider
  ms: number
}

/** The followed tune's links, top to bottom. */
export const SAMPLE_LINKS: readonly SampleLink[] = [
  { title: 'Forked Deer', provider: 'apple_music', ms: 161_000 },
  { title: 'Forked Deer / Sally Ann', provider: 'spotify', ms: 192_000 },
  { title: 'Forked Deer (live)', provider: 'youtube', ms: 245_000 },
]

/** The musician's own recording on the followed tune's card, with whose it is and the day. */
export const SAMPLE_RECORDING = {
  title: 'Floyd, Virginia',
  meta: [YOUR_RECORDING, 'Nov 22'].join(' · '),
  ms: 108_000,
} as const

const tune = (
  name: string,
  key: string,
  status: TuneStatus,
  { mode = 'major', violinTuning = null }: { mode?: Mode; violinTuning?: string | null } = {},
): SampleTune => ({ name, key, mode, status, violinTuning })

export const SAMPLE_TUNES: readonly SampleTune[] = [
  tune('June Apple', 'A', 'known'),
  tune('The Butterfly', 'E', 'known', { mode: 'minor' }),
  FEATURED_TUNE,
  tune('Sail Away Ladies', 'G', 'known'),
  tune('Boatman', 'G', 'known'),
  tune('Five Miles from Town', 'D', 'learning'),
  tune('Blackberry Blossom', 'G', 'want_to_learn'),
  tune('The Silver Spear', 'D', 'known'),
  tune("Fun's All Over", 'C', 'learning'),
  tune('Half Past Four', 'A', 'known'),
  tune('Hollow Poplar', 'G', 'want_to_learn'),
  tune('Too Young to Marry', 'D', 'known', { violinTuning: 'ADAE' }),
  tune('Waynesboro', 'G', 'learning'),
  tune('Yellow Barber', 'D', 'want_to_learn'),
]

/** The chips over the list, in order. Each filter turns on its own chip in turn. */
export const FILTER_CHIPS: readonly SampleFilterChip[] = [
  { label: KEY, filter: { kind: 'key', key: 'D' }, turnsOnAt: 'keyD' },
  {
    label: TUNING_HEADER,
    filter: { kind: 'violinTuning', tuning: 'ADAE' },
    turnsOnAt: 'violinADAE',
  },
  { label: STATUS_SCOPE, filter: { kind: 'status', status: 'learning' }, turnsOnAt: 'learning' },
  { label: DETAIL_LABELS.tune_type, filter: null, turnsOnAt: null },
]

/** Report whether `chip` is on once the filters up to `step` are. */
export function chipIsOn(chip: SampleFilterChip, step: FilterStep): boolean {
  return (
    chip.turnsOnAt !== null && FILTER_STEPS.indexOf(step) >= FILTER_STEPS.indexOf(chip.turnsOnAt)
  )
}

function filterLabel(filter: SampleFilter): string {
  switch (filter.kind) {
    case 'key':
      return `${KEY}: ${filter.key}`
    case 'violinTuning':
      return `${INSTRUMENT_LABELS.violin}: ${filter.tuning}`
    case 'status':
      return STATUS_LABELS[filter.status]
  }
}

/** The chip's text at `step`: its name at rest, and its filter once on. */
export function chipLabel(chip: SampleFilterChip, step: FilterStep): string {
  return chip.filter !== null && chipIsOn(chip, step) ? filterLabel(chip.filter) : chip.label
}

function keeps(filter: SampleFilter, sample: SampleTune): boolean {
  switch (filter.kind) {
    case 'key':
      return sample.key === filter.key
    case 'violinTuning':
      return sample.violinTuning === filter.tuning
    case 'status':
      return sample.status === filter.status
  }
}

/** The tunes still listed once the filters up to `step` are on. */
export function listedTunes(step: FilterStep): SampleTune[] {
  const filters = FILTER_CHIPS.filter((chip) => chipIsOn(chip, step)).flatMap((chip) =>
    chip.filter === null ? [] : [chip.filter],
  )
  return SAMPLE_TUNES.filter((sample) => filters.every((filter) => keeps(filter, sample)))
}

/** Where the filter drawing stands after `stepsPassed` steps: how far the list has narrowed, and whether the one tune left has grown into the card. */
interface FilterProgress {
  filter: FilterStep
  showsCard: boolean
}

/** One filter turns on per step, and the step after the last filter grows the card. */
export function filterProgress(stepsPassed: number): FilterProgress {
  const lastFilter = FILTER_STEPS.length - 1
  return {
    filter: FILTER_STEPS[Math.min(Math.max(stepsPassed, 0), lastFilter)] ?? 'all',
    showsCard: stepsPassed > lastFilter,
  }
}
