import { TUNE_LIMITS, type Instrument } from '../../api/vocabulary'
import { SITE_URL } from '../../auth/links'
import { INSTRUMENT_LABELS } from '../../constants'
import { countTunes, countTunesTitleCase, formatBytes, formatCount } from '../../text/format'
import { localIsoDate } from '../../text/localDate'
import { KEY } from '../../ui/keyName'
import { LINK_FIELD } from '../links/pasteLinkCopy'
import { DETAIL_LABELS } from '../tune/detailFields'
import { MIXED } from '../selection/selectionCopy'
import { STATUS_HEADER, TITLE_FIELD, TUNING_HEADER } from '../tune/tuneFormCopy'
import { NOTES_SECTION } from '../tune/tuneScreenCopy'
import { IMPORT_LIMIT } from './review/reviewModel'
import type { PlainTarget } from './table/targets'

export const IMPORT_TUNES = 'Import Tunes'

/** What each page of the import is called, in its title and on the row that opens it. */
export const PHOTOS = 'Photos'
export const GOOGLE_SHEETS = 'Google Sheets'
export const PASTE = 'Paste'
export const PLAYLIST_LINK = 'Playlist Link'
export const FILE = 'File'
export const CHOOSE_A_TAB = 'Choose a Tab'
export const COLUMNS = 'Columns'
export const REVIEW = 'Review'

export const SOURCE_INTRO =
  'Start with any list you keep. You can import as many as you like, and check everything before it is added.'
export const TAKE_PHOTO = 'Take Photo'
export const TAKE_PHOTO_DETAIL = 'A handwritten or printed list'
export const CHOOSE_PHOTOS = 'Choose Photos'
export const CHOOSE_PHOTOS_DETAIL = 'Pictures or screenshots of lists or notes'
export const PHOTOS_DETAIL = 'Pictures of a handwritten or printed list, or screenshots of notes'
export const GOOGLE_SHEETS_DETAIL = 'Sign in to Google and choose a sheet'
export const PASTE_DETAIL = 'A list, spreadsheet cells, or links'
export const PASTE_DETAIL_LARGE = 'A list, spreadsheet cells, or links to tracks'
export const PLAYLIST_LINK_DETAIL = 'Apple Music or TIDAL\nSpotify is coming soon'
export const PLAYLIST_LINK_DETAIL_LARGE = 'Apple Music or TIDAL. Spotify is coming soon.'
export const CHOOSE_FILE = 'Choose File'
export const CHOOSE_FILE_BUTTON = 'Choose File…'
export const FILE_DETAIL = 'Excel, CSV, or text'
export const DROP_NOTE = 'You can also drop photos or a file anywhere in this window.'
export const HELP_WITH_IMPORTING = 'Help with importing'
export const IMPORT_OFFLINE =
  "You're offline. Photos, Google Sheets, and playlist links need a connection. Paste and files still work, but may need more fixes."

export const DISCARD_IMPORT_TITLE = 'Discard this import?'
export const DISCARD_IMPORT_MESSAGE = 'The tunes in this import will not be added to your catalog.'

export const ONE_FILE_ONLY = 'Crosstune can import one file at a time.'
/** Why a file of a kind that no source reads is refused. `extension` is its name's, if any. */
export function unknownFileKind(extension: string | null): string {
  const kind = extension === null ? 'this kind of file' : `.${extension} files`
  return `Crosstune can't import ${kind}. It can import photos, Excel (.xlsx), CSV (.csv), and text (.txt) files.`
}
export const FILE_NOT_READABLE =
  "Crosstune can't open this file. Save it as Excel (.xlsx) or CSV (.csv), then try again."
export const FILE_LOCKED = 'This file has a password. Remove the password, then try again.'
export function fileTooLarge(maxBytes: number): string {
  return `This file is too large to import. The maximum size is ${formatBytes(maxBytes)}.`
}
/** For a workbook of an accepted size whose content is too large once it is unpacked. */
export const WORKBOOK_TOO_LARGE =
  'This spreadsheet has too much in it to import. Save the sheet with your tunes as a CSV file, then try again.'
export const NO_TUNES_IN_FILE = 'No tunes found in this file.'
export const READER_NOT_LOADED =
  "Crosstune can't open this file right now. Check your connection, reload the page, then try again."
export const MERGE_TUNE_GONE =
  'A tune you chose to merge with is no longer in your catalog. Check your choices, then add again.'

export const PASTE_LABEL = 'Your tunes'
export const PASTE_PLACEHOLDER = 'Paste your tunes, one per line'

export const IMPORT_STATUS_LABEL = STATUS_HEADER
export const IMPORT_LIST_LABEL = 'Add These to a List'
export const NO_IMPORT_LIST = "Don't Add"
export const NEW_IMPORT_LIST = 'New List'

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
  tunings: 'Tunings',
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

/** The title of the last page, which says that the write is done. */
export function tunesAddedTitle(n: number): string {
  return `${countTunes(n)} added`
}

export const IMPORT_ANOTHER_LIST = 'Import Another List'

/** How many questions of the review still need an answer before Add. */
export function leftToChooseText(n: number): string {
  return `${formatCount(n)} left to choose`
}

/** Under the status for all tunes, when the tunes do not share one. */
export function mixedStatusHelp(n: number): string {
  return `${MIXED}. Choosing one changes all ${countTunes(n)}.`
}

export function photoPageName(index: number): string {
  return `Page ${index + 1}`
}

/** The default name of a list made by an import: "Imported" and the local date. */
export function importListName(date: Date): string {
  return `Imported ${localIsoDate(date)}`
}
