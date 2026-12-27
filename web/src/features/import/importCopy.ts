import { TUNE_LIMITS, type Instrument } from '../../api/vocabulary'
import { SITE_URL } from '../../auth/links'
import { INSTRUMENT_LABELS } from '../../constants'
import { countTunes, countTunesTitleCase } from '../../text/format'
import { localIsoDate } from '../../text/localDate'
import { KEY } from '../../ui/keyName'
import { LINK_FIELD } from '../links/pasteLinkCopy'
import { DETAIL_LABELS } from '../tune/detailFields'
import { STATUS_HEADER, TITLE_FIELD, TUNING_HEADER } from '../tune/tuneFormCopy'
import { NOTES_SECTION } from '../tune/tuneScreenCopy'
import { IMPORT_LIMIT } from './review'
import type { PlainTarget } from './table/targets'

export const IMPORT_TUNES = 'Import Tunes'

export const PASTE_LABEL = 'Your tunes'
export const PASTE_PLACEHOLDER = 'Paste your tunes, one per line'
export const OPEN_FILE = 'Open a File…'
export const TEXT_FILES_ONLY = 'Crosstune can open .txt files only.'

export const IMPORT_STATUS_LABEL = STATUS_HEADER
export const IMPORT_GENRE_LABEL = DETAIL_LABELS.genre
export const IMPORT_LIST_LABEL = 'Add These to a List'
export const NO_IMPORT_LIST = "Don't Add"
export const NEW_IMPORT_LIST = 'New List'

export const ALREADY_IN_CATALOG = 'Already in your catalog'
export const SHORTENED_NOTE = `Shortened to ${TUNE_LIMITS.title} characters`
export const OVER_LIMIT_NOTE = `Only the first ${IMPORT_LIMIT} tunes are shown. Import the rest separately.`

export const WHAT_CAN_I_PASTE = 'What can I paste?'
export const RECORDINGS_NOTE =
  'This imports tune titles. To bring in recordings, upload them on the Recordings screen. You can choose many files at once.'
export const IMPORT_HELP_URL = `${SITE_URL}/help/import`

export const COLUMN_TARGET_LABELS: Readonly<Record<PlainTarget, string>> = {
  title: TITLE_FIELD,
  alternate_titles: DETAIL_LABELS.alternate_titles,
  status: STATUS_HEADER,
  key: KEY,
  modes: DETAIL_LABELS.mode,
  genre: DETAIL_LABELS.genre,
  tune_type: DETAIL_LABELS.tune_type,
  time_signature: DETAIL_LABELS.time_signature,
  part_structure: DETAIL_LABELS.part_structure,
  composer_names: DETAIL_LABELS.composer,
  learned_from_names: DETAIL_LABELS.learned_from,
  learned_on: DETAIL_LABELS.learned_on,
  notes: NOTES_SECTION,
  links: LINK_FIELD,
  dont_import: "Don't Import",
  choose_instrument: 'Choose',
}

/** Names a value of the list that Crosstune could not use, on its row. */
export function notImportedValue(label: string, value: string): string {
  return `${label} ${value}`
}

/** The label of a tuning that names no instrument. */
export const TUNING_LABEL = TUNING_HEADER

export function tuningLabel(instrument: Instrument): string {
  return `${INSTRUMENT_LABELS[instrument]} Tuning`
}

export function includeLabel(title: string): string {
  return `Include ${title}`
}

export function addTunesLabel(n: number): string {
  return `Add ${countTunesTitleCase(n)}`
}

export function addedTunesToast(n: number): string {
  return `Added ${countTunes(n)}`
}

/** The default name of a list made by an import: "Imported" and the local date. */
export function importListName(date: Date): string {
  return `Imported ${localIsoDate(date)}`
}
