import { TUNE_LIMITS, type Instrument } from '../../api/vocabulary'
import { SITE_URL } from '../../auth/links'
import { INSTRUMENT_LABELS, PROVIDER_LABELS } from '../../constants'
import { instrumentName } from '../../domain/instruments'
import { countTunes, countTunesTitleCase, formatBytes, formatCount } from '../../text/format'
import { localIsoDate } from '../../text/localDate'
import { KEY } from '../../ui/keyName'
import { LINK_FIELD } from '../links/pasteLinkCopy'
import { DETAIL_LABELS } from '../tune/detailFields'
import { MIXED } from '../selection/selectionCopy'
import { STATUS_HEADER, TITLE_FIELD, TUNING_HEADER } from '../tune/tuneFormCopy'
import { NOTES_SECTION } from '../tune/tuneScreenCopy'
import { IMPORT_LIMIT } from './review/reviewModel'
import type { MergeChange } from './review/merge'
import type { TuningAnswer } from './review/tunings'
import type { PlaylistService } from './sources/playlistLink'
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
/** In place of its detail, for a source that this build cannot open. */
export const COMING_SOON = 'Coming soon'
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

/** The question of the page that asks before photos are read by AI. */
export const READ_PHOTOS_QUESTION = 'Read your list with AI?'
export const READ_PHOTOS_REASON =
  "AI can read handwriting, so you don't have to type your tunes. To do this, Crosstune sends your photos to Anthropic, an AI company."
export const PHOTOS_KEPT_NOTE = "Only the photos you choose are sent. Crosstune doesn't keep them."
export const PHOTOS_DELETED_NOTE =
  "Anthropic normally deletes them within 30 days, and doesn't use them to train AI."
/** The question of the page that asks before a list in text is read by AI. */
export const READ_TEXT_QUESTION = 'Read this list with AI?'
export const READ_TEXT_REASON =
  "Crosstune can't read this list on its own. AI can find the tunes in it. To do this, Crosstune sends the text of your list to Anthropic, an AI company."
export const TEXT_KEPT_NOTE = "Crosstune doesn't keep it."
export const TEXT_DELETED_NOTE =
  "Anthropic normally deletes it within 30 days, and doesn't use it to train AI."
export function freePlanReadsText(limit: number): string {
  return `The free plan includes ${countReads(limit)}. Each photo or list uses one.`
}
export const UNDER_18_NOTE = 'If you are under 18, ask a parent or guardian first.'
export const ALLOW_AND_CONTINUE = 'Allow and Continue'
export const NOT_NOW = 'Not Now'

const countReads = (n: number, kind = 'AI') =>
  n === 1 ? `1 ${kind} read` : `${formatCount(n)} ${kind} reads`

export const PHOTOS_INTRO = 'Handwritten lists, printed lists, and screenshots of notes.'
export const DROP_PHOTOS = 'Drop photos here'
export const CHOOSE_PHOTOS_BUTTON = `${CHOOSE_PHOTOS}…`
export const ADD_PAGE = 'Add Page'
export const INCLUDE_EVERY_PAGE = 'Include every page of your list.'
export const ADD_EVERY_PAGE = 'Add every page of your list.'
/** The free AI reads that are left, and how many of them the pages of this import use. */
export function freeReadsText(left: number, uses: number): string {
  const has = `You have ${countReads(left, 'free AI')} left.`
  return uses === 0 ? has : `${has} This uses ${formatCount(uses)}.`
}
type PhotoLimit = { kind: 'free' | 'month'; left: number } | { kind: 'import'; most: number }

/** Says that not every chosen photo was added, and which limit left the others out. */
export function photosLeftOutText(added: number, limit: PhotoLimit): string {
  const reason = photoLimitText(limit)
  if (added === 0) return reason
  const first =
    added === 1
      ? 'Only the first photo was added.'
      : `Only the first ${formatCount(added)} photos were added.`
  return `${first} ${reason}`
}

function photoLimitText(limit: PhotoLimit): string {
  switch (limit.kind) {
    case 'free':
      return freeReadsText(limit.left, 0)
    case 'month':
      return `You can read ${formatCount(limit.left)} more this month.`
    case 'import':
      return `One import can have up to ${formatCount(limit.most)}.`
  }
}
export const removePageName = (index: number) => `Remove page ${formatCount(index + 1)}`
export const PHOTO_STEPS = [
  'Take a clear photo of each page, or a screenshot of your notes.',
  'Add all the pages here.',
  'Crosstune finds the tunes with AI. It asks you the first time.',
  'Check the tunes, fix any mistakes, and add them.',
]
export const PHOTO_TIP = 'Good light and a flat page help Crosstune read handwriting.'
export const GET_PREMIUM = 'Get Premium'

/** Why photos cannot be read now. */
export function freeReadsUsedText(limit: number): string {
  return `You have used your ${countReads(limit, 'free AI')}. You can still paste a list, or get Premium to read more photos.`
}
export const DAY_LIMIT_REACHED =
  "You've reached today's limit for reading photos. Try again tomorrow, or paste your list."
const MONTH_DAY = new Intl.DateTimeFormat('en', { month: 'long', day: 'numeric', timeZone: 'UTC' })
/** `resetsOn` is the day that the limit starts again. */
export function monthLimitText(resetsOn: Date): string {
  return `You've reached this month's limit for reading photos. You can read more from ${MONTH_DAY.format(resetsOn)}, or paste your list.`
}
export const PHOTOS_UNAVAILABLE =
  "Reading photos isn't available right now. Try again later, or paste your list."

export function readingPageText(page: number, total: number): string {
  return `Reading page ${formatCount(page)} of ${formatCount(total)}`
}
export const PAGE_FAILED = "Crosstune couldn't read this page. Try again, or take a clearer photo."
export const PAGE_NO_CONNECTION =
  "Crosstune couldn't read this page. Check your connection, then try again."
export const NO_TUNES_ON_PAGE = 'No tunes found on this page.'
/** Tells the button of one page from those of the others. */
export const retryPageName = (action: string, page: string) => `${action}, ${page}`
/** Shows while AI reads a list in text. */
export const READING_LIST = 'Reading your list…'
/** Shows on the review of a list that AI should have read and did not. */
export const NOT_READ_BY_AI = "AI didn't read this list. Check the tunes before you add them."
/** Names the part of a photo that a tune was read from. */
export const LINE_AS_WRITTEN = 'The line as written'
export const PREVIOUS_PAGE = 'Previous Page'
export const NEXT_PAGE = 'Next Page'
export function pageOfText(index: number, total: number): string {
  return `${photoPageName(index)} of ${formatCount(total)}`
}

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
/** For a CSV, TSV, or text file of an accepted size that holds too many cells, lines, or tunes. */
export const TEXT_FILE_TOO_LARGE =
  'This file has too much in it to import. Split it into smaller files, then try again.'
export const PASTE_TOO_LARGE =
  'This text is too long to import. Paste a smaller part of it, then try again.'
export const NO_TUNES_IN_FILE = 'No tunes found in this file.'
export const READER_NOT_LOADED =
  "Crosstune can't open this file right now. Check your connection, reload the page, then try again."
/** For a pasted text, when the code that reads a table in it did not load. */
export const PASTE_NOT_LOADED =
  "Crosstune can't read this text right now. Check your connection, reload the page, then try again."
export const MERGE_TUNE_GONE =
  'A tune you chose to merge with is no longer in your catalog. Check your choices, then add again.'
export const CHOSEN_LIST_GONE =
  'The list you chose was deleted. Check your choices, then add again.'

export const PASTE_LABEL = 'Your Tunes'
export const PASTE_PLACEHOLDER = 'Paste your tunes, one per line'
export const PASTE_NOTE =
  "Paste a list, spreadsheet cells, or links to tracks. It doesn't need to be tidy."
export const PASTE_INTRO = 'A list, spreadsheet cells, or links to tracks.'
export const PASTE_PLACEHOLDER_LARGE = "Paste here. It doesn't need to be tidy."
export const FILE_INTRO = 'Excel, CSV, or text.'
export const DROP_A_FILE = 'Drop a file here'
export const FILE_KINDS = 'Excel (.xlsx), CSV (.csv), or text (.txt)'
export const PLAYLIST_LINK_PLACEHOLDER = 'Paste a link'
export const WHERE_TO_FIND_LINK = 'Where to find the link'
/** What to do on each music service, on a phone. */
export const PLAYLIST_SERVICE_STEPS = [
  { service: 'Apple Music', step: 'Share the playlist, then copy its link.' },
  { service: 'TIDAL', step: 'Make the playlist public, then copy its link.' },
  { service: 'Spotify', step: 'Coming soon.' },
]
export const SPOTIFY_COMING_SOON =
  'Spotify playlists are coming soon. Apple Music and TIDAL links work now.'
export const NOT_A_PLAYLIST_LINK = 'Paste a link to an Apple Music or TIDAL playlist.'
/** For a playlist that is private or missing. */
export const PLAYLIST_NOT_OPEN =
  "Crosstune can't open this playlist. Make sure it is shared or public, then try again."
export const SERVICE_TOO_SLOW = 'The music service took too long. Try again.'
/** For a service that failed or stays busy. */
export const PLAYLIST_FAILED = "Crosstune couldn't read this playlist. Try again."
export const PLAYLISTS_UNAVAILABLE =
  'Playlist links are not available right now. Try again later, or paste your list.'
export const PHOTOS_AND_PLAYLISTS_UNAVAILABLE =
  'Photos and playlist links are not available right now. Try again later, or paste your list.'
export const READING_PLAYLIST = 'Reading your playlist…'
export const PLAYLIST_PARTLY_READ =
  'Only part of this playlist was read. Try again to read the rest.'
/** Names the button that takes the part of a playlist that was read. */
export const continueWithTunesLabel = (n: number) => `Continue with ${countTunesTitleCase(n)}`

export const HOW_IT_WORKS = 'How it works'
const CHECK_AND_ADD = 'Check the tunes and add them.'
export const PASTE_STEPS = [
  'Copy your list from a notes app, a document, or a spreadsheet.',
  'Paste it here.',
  CHECK_AND_ADD,
]
export const PASTE_TIP =
  'Put each tune on its own line if you can. Keys and other details can stay on the line.'
/** What to do on each service before its link works, on a large screen. */
export const COPY_PLAYLIST_LINK = "Copy the playlist's link."
export const SHARE_PLAYLIST_FIRST = [
  { service: 'Apple Music', step: 'share the playlist first.' },
  { service: 'TIDAL', step: 'make the playlist public first.' },
]
export const PLAYLIST_STEPS = ['Paste the link here.', CHECK_AND_ADD]
export const PLAYLIST_TIP = "Crosstune can't open a private playlist."
export const CONTINUE_WITH_GOOGLE = 'Continue with Google'
export const CHOOSE_FROM_GOOGLE = 'Choose a sheet from Google'
export const GOOGLE_SHEETS_INTRO = 'Choose a sheet from your Google account.'
/** What the sign-in opens, before a person who worries about their account agrees to it. */
export const GOOGLE_SHEETS_ACCESS = 'Crosstune can open only the sheet you choose.'
export const GOOGLE_SHEETS_SIGN_IN = `Sign in to Google, then choose the sheet with your tunes. ${GOOGLE_SHEETS_ACCESS}`
export const GOOGLE_SHEETS_READ_ONLY =
  'Google will also mention editing. Crosstune only reads your sheet and never changes it.'
export const GOOGLE_SHEETS_STEPS = [
  'Sign in to Google.',
  'Choose the sheet with your tunes.',
  'If it has several tabs, choose one.',
  'Check that each column goes to the right place, then add your tunes.',
]
export const GOOGLE_SHEETS_TIP = 'Your columns can have any names and be in any order.'
export const SHEET_ACCESS_REFUSED =
  "Google didn't give access to the sheet. Try again and allow access."
export const SHEET_TOO_LARGE =
  'This sheet has too much in it to import. Split it into smaller sheets, then try again.'
export const NO_TUNES_IN_SHEET = 'No tunes found in this sheet.'
export const FILE_STEPS = [
  'Choose the file with your tunes.',
  'If it has columns, check that each one goes to the right place.',
  CHECK_AND_ADD,
]
export const FILE_TIP = 'From Numbers or another app, export your list as Excel or CSV first.'

/** While the titles of links are read from their services. */
export const LOOKING_UP_LINKS = 'Looking up links'
export function linksLookedUpText(done: number, total: number): string {
  return `${formatCount(done)} of ${total === 1 ? '1 link' : `${formatCount(total)} links`}`
}

export function tabsText(title: string, n: number): string {
  return `"${title}" has ${formatCount(n)} tabs.`
}
export const TABS_NOTE = 'Import one now, and the others after.'
export function rowsText(n: number): string {
  return n === 1 ? '1 row' : `${formatCount(n)} rows`
}

export function columnsFoundText(tunes: number, columns: number): string {
  const counted = columns === 1 ? '1 column' : `${formatCount(columns)} columns`
  return `Crosstune found ${countTunes(tunes)} in ${counted}.`
}
export const COLUMNS_NOTE = 'Change any column that looks wrong.'
/** On a large screen, where the columns are over the tunes. */
export const CHECK_THE_COLUMNS = 'Check that each column goes to the right place.'
export const YOUR_COLUMNS = 'Your Columns'
export const FIRST_ROW_IS_COLUMN_NAMES = 'First Row Is Column Names'
export const COLUMN_GOES_TO = 'Column goes to'
export const CHOOSE_TITLE_COLUMN = 'Choose the column that has the titles.'
/** Stands for a name that a column does not have, by its place counted from 1. */
export const unnamedColumn = (place: number) => `Column ${place}`
/** Tells a column from others with the same name. */
export const repeatedColumnName = (name: string, place: number) =>
  `${name}, ${unnamedColumn(place)}`
/** Why a column waits, where the reason is not beside it. */
export const columnReason = (name: string, reason: string) => `${name}: ${reason}`
/** Names the button that changes what a column is imported as. */
export const columnButtonName = (name: string, target: string) => `${name}: ${target}`
/** The groups of a column's menu, when its tuning has no instrument in its name. */
export const SUGGESTED = 'Suggested'
export const MORE_TUNINGS = 'More Tunings'
export const OTHER_COLUMNS = 'Other Columns'

export const IMPORT_STATUS_LABEL = STATUS_HEADER
export const IMPORT_LIST_LABEL = 'Add These to a List'
export const NO_IMPORT_LIST = "Don't Add"
export const NEW_IMPORT_LIST = 'New List'

export const SHORTENED_NOTE = `Shortened to ${TUNE_LIMITS.title} characters`
export const OVER_LIMIT_NOTE = `Only the first ${IMPORT_LIMIT} tunes are shown. Import the rest separately.`
/** A playlist is always read from its first track. */
export const PLAYLIST_OVER_LIMIT_NOTE = `Only the first ${IMPORT_LIMIT} tunes are shown. To import the rest, put them in another playlist.`

export const WHAT_CAN_I_PASTE = 'What can I paste?'
export const IMPORT_HELP_URL = `${SITE_URL}/help/import`
export const HELP_WITH_PASTING = 'Help with pasting'
export const PASTE_HELP_URL = `${IMPORT_HELP_URL}/paste`
export const HELP_WITH_PHOTOS = 'Help with photos'
export const PHOTOS_HELP_URL = `${IMPORT_HELP_URL}/photos`
export const HELP_WITH_PLAYLISTS = 'Help with playlists'
export const PLAYLISTS_HELP_URL = `${IMPORT_HELP_URL}/playlists`
export const HELP_WITH_GOOGLE_SHEETS = 'Help with Google Sheets'
export const SHEETS_HELP_URL = `${IMPORT_HELP_URL}/google-sheets`
export const HELP_WITH_FILES = 'Help with files'
export const FILES_HELP_URL = `${IMPORT_HELP_URL}/files`
export const HELP_WITH_COLUMNS = 'Help with columns'
export const COLUMNS_HELP_URL = `${FILES_HELP_URL}#check-the-columns`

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

/** With the instrument's full name, as in the menu of a column, whatever the person plays. */
export function fullTuningLabel(instrument: Instrument): string {
  return `${INSTRUMENT_LABELS[instrument]} Tuning`
}

export function includeLabel(title: string): string {
  return `Include ${title}`
}

export function addTunesLabel(n: number): string {
  return `Add ${countTunesTitleCase(n)}`
}

/** What Add does, which can be only merges. Merges beside new tunes are not in the count. */
export function writeTunesLabel(added: number, merged: number): string {
  return added === 0 && merged > 0 ? `Merge ${countTunesTitleCase(merged)}` : addTunesLabel(added)
}

/** The title of the last page when nothing merged. */
export function tunesAddedTitle(n: number): string {
  return `${countTunes(n)} added`
}

/** The title of the last page, which says that the write is done. */
export function importDoneTitle(added: number, merged: number): string {
  if (merged === 0) return tunesAddedTitle(added)
  return added === 0
    ? `${countTunes(merged)} merged`
    : `${tunesAddedTitle(added)}, ${formatCount(merged)} merged`
}

export const IMPORT_ANOTHER_LIST = 'Import Another List'
export const IMPORT_ANOTHER_NOTE =
  'Keep tunes somewhere else too? Import another list. Crosstune asks before it merges tunes with the same name.'

/** How many questions of the review still need an answer before Add. */
export function leftToChooseText(n: number): string {
  return `${formatCount(n)} left to choose`
}

/** For a screen reader, once the last question has its answer. */
export const NOTHING_LEFT_TO_CHOOSE = 'Nothing left to choose'
/** For a screen reader, what an answer about a tune does. */
export const answerResult = (title: string, note: string) => `${title}: ${note}`

/** Under the status for all tunes, when the tunes do not share one. */
export function mixedStatusHelp(n: number): string {
  return `${MIXED}. Choosing one changes all ${countTunes(n)}.`
}

export const SET_FOR_ALL = 'Set for All'
/** On a large screen the button opens a dialog. */
export const SET_FOR_ALL_BUTTON = `${SET_FOR_ALL}…`
export const NO_TUNES_FOUND = 'No tunes found.'

/** How many tunes a source gave, and on how many photo pages when there is more than one. */
export function tunesFoundText(n: number, pages = 0): string {
  const found = `${countTunes(n)} found`
  return pages > 1 ? `${found} on ${formatCount(pages)} pages` : found
}
/** How many tracks a playlist gave, and from which service. */
export function tracksFromText(n: number, service: PlaylistService): string {
  return `${n === 1 ? '1 track' : `${formatCount(n)} tracks`} from ${PROVIDER_LABELS[service]}.`
}
export const CLICK_TO_CHANGE = 'Click any value to change it.'
export const TAP_TO_CHANGE = 'Tap any value to change it.'

const withCount = (label: string, n: number) => `${label} (${formatCount(n)})`
export const hardToReadHeader = (n: number) => withCount('Hard to Read', n)
export const tunesHeader = (n: number) => withCount('Tunes', n)
export const sameNameHeader = (n: number) => withCount('Same Name', n)
export const tuningsHeader = (n: number) => withCount('Tunings', n)

/** On a row whose place in the list does not say it. */
export const HARD_TO_READ_NOTE = 'Hard to read'
export function notImportedNote(values: readonly string[]): string {
  return `Not imported: ${values.join(', ')}`
}
export function learnedFromText(names: readonly string[]): string {
  return `from ${names.join(', ')}`
}
export const editTuneName = (title: string) => `Edit ${title}`
export const moreDetailsName = (title: string) => `More details of ${title}`
export const keyOfTune = (title: string) => `Key of ${title}`
export const statusOfTune = (title: string) => `Status of ${title}`

const AND = new Intl.ListFormat('en', { type: 'conjunction' })

export const SAME_NAME_QUESTION = 'Are they the same tune, or different tunes that share a name?'
export const HOW_MERGING_WORKS = 'How merging works'
export const MERGE_HELP_URL = `${IMPORT_HELP_URL}#tunes-with-the-same-name`
/** How many rows share a name with a tune of the catalog. */
export function sameNameInCatalog(n: number): string {
  return n === 1
    ? '1 tune in this list has the same name as a tune in your catalog.'
    : `${countTunes(n)} in this list have the same name as tunes in your catalog.`
}
/** How many rows share a name only with an earlier row. */
export function sameNameInList(n: number): string {
  return n === 1
    ? '1 tune in this list has the same name as another tune in it.'
    : `${countTunes(n)} in this list have the same name as other tunes in it.`
}
/** The same for the tracks of a playlist, when `n` of them share one name. */
export const tracksWithOneName = (n: number) => `${formatCount(n)} tracks have the same name.`
export const MERGE = 'Merge'
export const KEEP_BOTH = 'Keep Both'
export const MERGE_ALL = 'Merge All'
export const KEEP_BOTH_FOR_ALL = 'Keep Both for All'
export const MERGE_WITH_WHICH = 'Merge with Which Tune?'
export const mergeName = (title: string) => `Merge ${title}`
export const keepBothName = (title: string) => `Keep both of ${title}`
export const THIS_LIST = 'This list'
export const YOUR_CATALOG = 'Your catalog'
/** In place of the details of a tune that has only a title. */
export const NO_DETAILS = 'No details'
/** Names a row of the import by its place in the list, counted from 1. */
export const tuneOfList = (place: number) => `Tune ${place}`
/** The same for a playlist, whose rows are tracks. */
export const trackOfList = (place: number) => `Track ${place}`
/** Tells a row, or a field of it, from others with the same name, by its place in the list. */
export const repeatedTuneName = (name: string, place: number, nameOfPlace = tuneOfList) =>
  `${name}, ${nameOfPlace(place)}`

export function keepBothNote(title: string, candidates: number): string {
  return candidates > 1 ? `Adds another ${title}.` : `Adds a second ${title}.`
}
export const MERGES_BOTH_LINKS = 'Adds one tune with both links.'
export const MERGES_INTO_ONE = 'Adds one tune.'

/** The name of each detail that a merge fills, in the order of the tune form. */
function mergedDetails(
  change: MergeChange,
  labels: { tuning: (instrument: Instrument) => string; capo: (instrument: Instrument) => string },
): string[] {
  const { tune, userTune, tuningInstruments, capoInstruments, links } = change
  return [
    ...(tune.alternate_titles ? [DETAIL_LABELS.alternate_titles] : []),
    ...(tune.key ? [KEY] : []),
    ...(tune.modes ? [DETAIL_LABELS.mode] : []),
    ...(tuningInstruments.length === 1 ? [TUNING_LABEL] : tuningInstruments.map(labels.tuning)),
    ...capoInstruments.map(labels.capo),
    ...(tune.composer_names ? [DETAIL_LABELS.composer] : []),
    ...(tune.genre ? [DETAIL_LABELS.genre] : []),
    ...(tune.tune_type ? [DETAIL_LABELS.tune_type] : []),
    ...(tune.time_signature ? [DETAIL_LABELS.time_signature] : []),
    ...(tune.part_structure ? [DETAIL_LABELS.part_structure] : []),
    ...(userTune.learned_from_names ? [DETAIL_LABELS.learned_from] : []),
    ...(userTune.learned_on ? [DETAIL_LABELS.learned_on] : []),
    ...(userTune.notes ? [NOTES_SECTION] : []),
    ...(links.length > 0 ? [links.length === 1 ? LINK_FIELD : 'Links'] : []),
  ]
}

/**
 * Say what a merge into a catalog tune writes. While the row's tuning waits for an answer, the
 * merge can still add it, so the note never says that nothing else changes.
 */
export function mergeNote(
  change: MergeChange,
  labels: Parameters<typeof mergedDetails>[1],
  isTuningWaiting: boolean,
): string | null {
  const details = mergedDetails(change, labels)
  const adds = details.length > 0 ? `Adds ${AND.format(details)}.` : null
  if (change.restoresFromArchive) {
    return ['Brings this tune back from your archive.', ...(adds ? [adds] : [])].join(' ')
  }
  if (isTuningWaiting) return adds
  return adds ? `${adds} Changes nothing else.` : 'Changes nothing.'
}

/** Names instruments inside a sentence, with a capital only at its start. */
function instrumentsInText(
  instruments: readonly Instrument[],
  played: ReadonlySet<Instrument>,
): string {
  const names = instruments.map((instrument, index) => {
    const name = instrumentName(instrument, played)
    return index === 0 ? name : name.toLowerCase()
  })
  return AND.format(names)
}

export function tuningsFoundText(n: number): string {
  return n === 1
    ? '1 tune in this list has a tuning.'
    : `${countTunes(n)} in this list have a tuning.`
}
export const WHICH_INSTRUMENT = 'Which instrument are these tunings for?'
export const ANOTHER_INSTRUMENT = 'Another Instrument'
export const NO_TUNINGS = "Don't Import Tunings"
export const CHANGE = 'Change'
/** For a screen reader: the Change button and what is chosen now. */
export const changeInstrumentName = (chosen: TuningAnswer, played: ReadonlySet<Instrument>) =>
  chosen === 'none' ? `${CHANGE}, ${NO_TUNINGS}` : `${CHANGE} ${instrumentName(chosen, played)}`
export const TUNING_HAS_NO_INSTRUMENT =
  "Crosstune can't tell which instrument these tunings are for."
/** Why the page asks, when every choice has every tuning. */
export function allUseTunings(
  instruments: readonly Instrument[],
  played: ReadonlySet<Instrument>,
): string {
  const both = instruments.length === 2 ? 'both' : 'all'
  return `${instrumentsInText(instruments, played)} ${both} use these tunings, so Crosstune can't tell which one you mean.`
}

const NONE_PLAYED: ReadonlySet<Instrument> = new Set()

/** That Add turns the instruments on in Settings. The person plays none of them yet. */
export function turnsOnText(instruments: readonly Instrument[]): string {
  return `${instrumentsInText(instruments, NONE_PLAYED)} will also be on in Settings, so your tunes show these tunings.`
}
/**
 * Why the page did not ask about the instruments. `turnedOn` holds the ones that Add turns on in
 * Settings, which can be none when a merge leaves the tunings out.
 */
export function onlyInstrumentText(
  instruments: readonly Instrument[],
  turnedOn: readonly Instrument[],
): string {
  const isOne = instruments.length === 1
  const reason = isOne
    ? 'Only this instrument uses these tunings.'
    : 'Only these instruments use these tunings.'
  if (turnedOn.length === 0) return reason
  if (turnedOn.length < instruments.length) return `${reason} ${turnsOnText(turnedOn)}`
  return `${reason} ${isOne ? 'It' : 'They'} will also be on in Settings, so your tunes show them.`
}

export function photoPageName(index: number): string {
  return `Page ${index + 1}`
}

/** The default name of a list made by an import: "Imported" and the local date. */
export function importListName(date: Date): string {
  return `Imported ${localIsoDate(date)}`
}
