import { TUNE_LIMITS, type Instrument } from '../../api/vocabulary'
import { STATUS_LABELS } from '../../constants'
import {
  tuningDisplay,
  tuningInstruments,
  isTuningKey,
  tuningKey,
  tuningKeyInstrument,
  tuningLabel,
  TUNING_KEYS,
  type TuningKey,
} from '../../domain/instruments'
import { DETAIL_LABELS, PART_MODE_LABELS } from './detailFields'
import { isMode, keyRowText } from './keyMode'
import { STATUS_HEADER } from './tuneFormCopy'
import { NO_INSTRUMENTS } from '../settings/useInstruments'
import { valuesFromRows, type TuneFormValues } from './tuneFormValues'
import type { RowKeyPill } from '../../ui/attributes/AttributeRowEditor'
import { storedDay } from '../../ui/form/calendarDay'
import { KEY } from '../../ui/keyName'
import { tuningDetailRows, tuningRowInstrument, type TuningRowId } from './tuningRows'
import type { TuneView } from './useTune'

/** The modes of a tune's later parts; the first part's mode shows with the key. */
const PART_MODE_IDS = ['b_part_mode', 'c_part_mode', 'd_part_mode'] as const
export type PartModeId = (typeof PART_MODE_IDS)[number]

export const isPartModeId = (id: string): id is PartModeId =>
  PART_MODE_IDS.some((partModeId) => partModeId === id)

/** Where a part's mode sits in the tune's modes: B Part Mode is the second. */
export const partModeIndex = (id: PartModeId): number => PART_MODE_IDS.indexOf(id) + 1

const PART_MODE_LABEL = {
  b_part_mode: PART_MODE_LABELS[1],
  c_part_mode: PART_MODE_LABELS[2],
  d_part_mode: PART_MODE_LABELS[3],
} satisfies Record<PartModeId, string>

export type AttributeId =
  | 'status'
  | 'tune_type'
  | 'part_structure'
  | 'is_crooked'
  | 'key'
  | 'alternate_titles'
  | TuningKey
  | 'time_signature'
  | PartModeId
  | 'genre'
  | 'composer'
  | 'learned_from'
  | 'learned_on'

/** The fields a menu picks: every field whose value comes from a fixed list, and Crooked. */
const MENU_IDS = [
  'status',
  'tune_type',
  'part_structure',
  'is_crooked',
  ...TUNING_KEYS,
  'time_signature',
  ...PART_MODE_IDS,
  'genre',
] as const satisfies readonly AttributeId[]

export type AttributeMenuId = (typeof MENU_IDS)[number]

export const isMenuId = (id: string): id is AttributeMenuId =>
  MENU_IDS.some((menuId) => menuId === id)

/** The fields whose Details row opens an editor rather than a menu. */
export type DetailId = Exclude<AttributeId, AttributeMenuId>

/**
 * The fields an editor sets. Crooked is only ever on or off, so its menu holds the switch, and
 * status always holds one of a few values, so its menu holds them all.
 */
export type EditorId = Exclude<AttributeId, 'is_crooked' | 'status'>

/**
 * The fields Add Detail… can offer: every one but status, which always holds a value, and the
 * tunings, which have rows of their own.
 */
export type AddableId = Exclude<AttributeId, 'status' | TuningKey>

/** A Details row: a field and its value as text. */
export type AttributeRow =
  | {
      kind: 'editor'
      id: DetailId
      label: string
      text: string
      /** The names a field of names holds, each shown as a capsule in place of `text`. */
      names?: readonly string[]
      /** The value as a screen reader should say it, where `text` reads wrongly aloud. */
      spokenText?: string
      /** A key, shown as its pill in place of `text`. */
      keyPill?: RowKeyPill
    }
  | {
      kind: 'menu'
      id: AttributeMenuId | TuningRowId
      menu: AttributeMenuId
      label: string
      /** Null for an unset tuning. */
      text: string | null
    }

/**
 * The fields Add Detail… sets at once to the value given here, rather than opening their editor.
 */
export const SET_WHEN_ADDED = {
  is_crooked: { is_crooked: true },
} as const satisfies Partial<Record<AddableId, Partial<TuneFormValues>>>

export const isSetWhenAdded = (id: AddableId): id is keyof typeof SET_WHEN_ADDED =>
  Object.hasOwn(SET_WHEN_ADDED, id)

/** The fields Details lists before the tunings, in its order. */
const EARLIER_DETAIL_IDS = [
  'status',
  'tune_type',
  'part_structure',
  'is_crooked',
  'key',
  'alternate_titles',
] as const satisfies readonly AttributeId[]

/** The fields after the tunings that Details lists, in its order. */
const LATER_DETAIL_IDS = [
  'time_signature',
  ...PART_MODE_IDS,
  'genre',
  'composer',
  'learned_from',
  'learned_on',
] as const satisfies readonly AddableId[]

/** A button under a tune's title. `value` is null while the field is empty. */
export interface PropertyButton {
  id: 'status' | 'tune_type' | 'time_signature' | 'genre' | TuningKey
  value: string | null
  /** True where a set tuning's value alone would not say which instrument it is for. */
  namesInstrument?: boolean
}

const LEARNED_ON_FORMAT = new Intl.DateTimeFormat('en-US', {
  month: 'short',
  day: 'numeric',
  year: 'numeric',
})

/** A stored YYYY-MM-DD read as a local calendar date, so no timezone moves it a day. */
export function formatLearnedOn(value: string): string {
  const day = storedDay(value)
  if (!day) return value
  return LEARNED_ON_FORMAT.format(new Date(day.year, day.month - 1, day.day))
}

/** An unrecognized status reads as Unknown, as the status glyph does. */
const statusText = (status: string) =>
  Object.hasOwn(STATUS_LABELS, status)
    ? STATUS_LABELS[status as keyof typeof STATUS_LABELS]
    : STATUS_LABELS.want_to_learn

const orNull = (value: string | null | undefined) => value || null

/** What a field is called: on its button, row, menu, and editor, and in Add Detail…'s menu. */
export function attributeLabel(id: AttributeId, played: ReadonlySet<Instrument>): string {
  if (isTuningKey(id)) return tuningLabel(tuningKeyInstrument(id), played)
  return fieldLabel(id)
}

/** What a field other than a tuning is called. */
export function fieldLabel(id: Exclude<AttributeId, TuningKey>): string {
  if (isPartModeId(id)) return PART_MODE_LABEL[id]
  if (id === 'status') return STATUS_HEADER
  if (id === 'key') return KEY
  return DETAIL_LABELS[id]
}

/** The names a field of names holds, which its row shows as capsules. */
const namesOf = (view: TuneView, id: 'composer' | 'learned_from'): readonly string[] =>
  id === 'composer' ? view.tune.composer_names : view.userTune.learned_from_names

// The modes the editors read and write, in part order: a value this client does not know drops
// out, as the form drops it.
const knownModes = (view: TuneView) => view.tune.modes.filter(isMode)

/** A field's value as its Details row shows it, or null while it holds none. */
function detailText(view: TuneView, id: Exclude<AttributeId, TuningKey>): string | null {
  const { tune, userTune } = view
  if (isPartModeId(id)) return knownModes(view)[partModeIndex(id)] ?? null
  switch (id) {
    case 'status':
      return statusText(userTune.status)
    case 'is_crooked':
      return tune.is_crooked ? DETAIL_LABELS.is_crooked : null
    case 'key':
      // The key editor sets the first part's mode beside the key, so the row shows both.
      return keyRowText(tune.key, tune.modes[0])?.text ?? null
    case 'alternate_titles':
      return orNull(valuesFromRows(tune, userTune).alternate_titles)
    case 'composer':
    case 'learned_from':
      return orNull(namesOf(view, id).join(', '))
    case 'learned_on':
      return userTune.learned_on ? formatLearnedOn(userTune.learned_on) : null
    default:
      return orNull(tune[id])
  }
}

/**
 * The Details rows of a tune: every field that holds a value, and the tuning of each instrument the
 * musician plays whether set or not, in their usual order. A row of a field a menu picks opens that
 * menu; any other opens its field's editor.
 */
export function detailRows(view: TuneView, played: ReadonlySet<Instrument>): AttributeRow[] {
  const fieldRows = (id: Exclude<AttributeId, TuningKey>): AttributeRow[] => {
    const text = detailText(view, id)
    if (!text) return []
    const label = fieldLabel(id)
    if (isMenuId(id)) return [{ kind: 'menu', id, menu: id, label, text }]
    const row = { kind: 'editor', id, label, text } as const
    if (id === 'composer' || id === 'learned_from') return [{ ...row, names: namesOf(view, id) }]
    if (id === 'key') return [{ ...row, ...keyRowText(view.tune.key, view.tune.modes[0]) }]
    return [row]
  }
  return [
    ...EARLIER_DETAIL_IDS.flatMap(fieldRows),
    ...tuningDetailRows(view.tune.tunings, played, { showsUnset: true }).map(
      (row): AttributeRow => ({
        kind: 'menu',
        ...row,
        menu: tuningKey(tuningRowInstrument(row.id)),
      }),
    ),
    ...LATER_DETAIL_IDS.flatMap(fieldRows),
  ]
}

/**
 * The fields a tune leaves empty, in Details' order, for Add Detail…'s menu. Modes are stored in
 * part order with no gaps, so only the part after the last one set can take a mode.
 */
export function addableDetails(view: TuneView): AddableId[] {
  const { tune } = view
  const nextPart = knownModes(view).length
  // Stored modes this client does not know take part places too.
  const hasRoom = tune.modes.length < TUNE_LIMITS.modes
  const isEmpty = (id: Exclude<AttributeId, TuningKey>) =>
    isPartModeId(id) ? hasRoom && partModeIndex(id) === nextPart : detailText(view, id) === null
  return [
    ...(tune.tune_type ? [] : (['tune_type'] as const)),
    ...(tune.part_structure ? [] : (['part_structure'] as const)),
    ...(tune.is_crooked ? [] : (['is_crooked'] as const)),
    ...(['key', 'alternate_titles'] as const).filter(isEmpty),
    ...LATER_DETAIL_IDS.filter(isEmpty),
  ]
}

/**
 * The buttons under a tune's title: status, then type, time signature, and genre when set, then a
 * tuning for each instrument whose tuning or capo the tune holds, played or not, so a stored tuning
 * never goes out of sight.
 * @param offersEmptyTunings Also shows an empty tuning for each instrument the musician plays.
 */
export function propertyButtons(
  view: TuneView,
  played: ReadonlySet<Instrument>,
  { offersEmptyTunings }: { offersEmptyTunings: boolean },
): PropertyButton[] {
  const { tune, userTune } = view
  const button = (id: PropertyButton['id'], value: string | null): PropertyButton => ({ id, value })
  const whenSet = (id: 'tune_type' | 'time_signature' | 'genre'): PropertyButton[] => {
    const value = orNull(tune[id])
    return value === null ? [] : [button(id, value)]
  }
  const shown = tuningInstruments(offersEmptyTunings ? played : NO_INSTRUMENTS, tune)
  // Two instruments can share a tuning's name, so only the one instrument played goes unnamed.
  const namesInstrument = (instrument: Instrument) =>
    shown.length > 1 || played.size > 1 || !played.has(instrument)
  return [
    button('status', statusText(userTune.status)),
    ...whenSet('tune_type'),
    ...whenSet('time_signature'),
    ...whenSet('genre'),
    ...shown.map((instrument) => ({
      ...button(tuningKey(instrument), tuningDisplay(instrument, tune.tunings)),
      namesInstrument: namesInstrument(instrument),
    })),
  ]
}
