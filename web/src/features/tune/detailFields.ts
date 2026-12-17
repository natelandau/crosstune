import { TIME_SIGNATURES, TUNE_LIMITS } from '../../api/vocabulary'
import { GENRES, PART_STRUCTURES, TUNE_TYPES } from '../../constants'

export type DetailField =
  | {
      kind: 'text'
      key: 'alternate_titles'
      label: string
      maxLength?: number
    }
  | {
      kind: 'pick'
      key: 'genre' | 'time_signature' | 'tune_type' | 'part_structure'
      label: string
      options: readonly string[]
      other: boolean
      maxLength?: number
    }
  | { kind: 'names'; key: 'composer_names' | 'learned_from_names'; label: string }
  | { kind: 'modes'; key: 'modes'; label: string }
  | { kind: 'switch'; key: 'is_crooked'; label: string; help?: string }
  | { kind: 'date'; key: 'learned_on'; label: string }

/** What each detail field is called, on the tune form and in the bulk edit sheet alike. */
export const DETAIL_LABELS = {
  alternate_titles: 'Also Known As',
  composer: 'Composer',
  mode: 'Mode',
  genre: 'Genre',
  time_signature: 'Time Signature',
  tune_type: 'Type',
  part_structure: 'Parts',
  is_crooked: 'Crooked',
  learned_from: 'Learned From',
  learned_on: 'Learned On',
} as const

/** The stored list each names field edits, on the tune page, the tune form, and batch edit. */
export const NAMES_VALUE = {
  composer: 'composer_names',
  learned_from: 'learned_from_names',
} as const

/** The names field each stored list belongs to: `NAMES_VALUE` read the other way. */
export const NAMES_ATTRIBUTE = Object.fromEntries(
  Object.entries(NAMES_VALUE).map(([attribute, value]) => [value, attribute]),
) as { [A in keyof typeof NAMES_VALUE as (typeof NAMES_VALUE)[A]]: A }

/** The composer the Composer editor always offers, the one most tunes have. */
export const TRADITIONAL = 'Traditional'

/** Each part's mode row, in part order. The first covers the whole tune when it has one mode. */
export const PART_MODE_LABELS = ['Mode', 'B Part Mode', 'C Part Mode', 'D Part Mode'] as const

export const ADD_PART_MODE = 'Add Mode for Another Part'

const CROOKED_HELP = 'An odd number of beats or bars in a part.'

/** The Details card's own footer. The rule governs one field but belongs to the card, because
 *  help text inside a card reads as another row. */
export const DETAILS_FOOTER = 'Separate alternate names with commas.'

/** The fields a player touches rarely, in the order they read down the Details list. */
export const DETAIL_FIELDS: readonly DetailField[] = [
  {
    kind: 'text',
    key: 'alternate_titles',
    label: DETAIL_LABELS.alternate_titles,
  },
  { kind: 'names', key: 'composer_names', label: DETAIL_LABELS.composer },
  { kind: 'modes', key: 'modes', label: DETAIL_LABELS.mode },
  {
    kind: 'pick',
    key: 'genre',
    label: DETAIL_LABELS.genre,
    options: GENRES,
    other: true,
    maxLength: TUNE_LIMITS.genre,
  },
  // The form swaps in the types ordered for the tune's genre.
  {
    kind: 'pick',
    key: 'tune_type',
    label: DETAIL_LABELS.tune_type,
    options: TUNE_TYPES,
    other: true,
    maxLength: TUNE_LIMITS.tune_type,
  },
  {
    kind: 'pick',
    key: 'time_signature',
    label: DETAIL_LABELS.time_signature,
    options: TIME_SIGNATURES,
    other: false,
  },
  {
    kind: 'pick',
    key: 'part_structure',
    label: DETAIL_LABELS.part_structure,
    options: PART_STRUCTURES,
    other: true,
    maxLength: TUNE_LIMITS.part_structure,
  },
  {
    kind: 'switch',
    key: 'is_crooked',
    label: DETAIL_LABELS.is_crooked,
    help: CROOKED_HELP,
  },
  { kind: 'names', key: 'learned_from_names', label: DETAIL_LABELS.learned_from },
  { kind: 'date', key: 'learned_on', label: DETAIL_LABELS.learned_on },
]
