import { countRecordings, formatBytes, formatCount } from '../../text/format'
import { countRecordingsTitleCase, NAME_LOCATION_TITLE } from '../recordings/recordingsCopy'

export const SIGN_OUT = 'Sign Out'
export const ACCOUNT_OFFLINE = 'Signing out and deleting your account need a connection.'
export const SIGNED_IN_OFFLINE = 'Signed in (offline)'
export const TEXT_SIZE_LABEL = 'Text Size'
export const THEME_LABEL = 'Theme'
export const QUALITY_LABEL = 'Quality'
/** The Sync group's row for the recording transfers. */
export const TRANSFERS_LABEL = 'Recordings'
export const APPEARANCE_HELP =
  'These apply to this device only. System follows the phone when it switches.'
export const QUALITY_HELP = 'Higher quality makes larger files.'
export const REMOVE_DOWNLOADS = 'Remove Downloaded Audio'
export const REMOVE_DOWNLOADS_HELP =
  'Frees up space on this device. Your recordings stay in your account and download again when you play them. Anything not yet saved to your account is kept.'
export const ONE_REJECTED = '1 change was rejected by the server and is only on this device.'
export const rejectedChanges = (count: number) =>
  count === 1
    ? ONE_REJECTED
    : `${formatCount(count)} changes were rejected by the server and are only on this device.`
export const SYNC_NOW = 'Sync Now'
export const audioOnDevice = (bytes: number) => `${formatBytes(bytes)} of audio on this device`
export const DOWNLOADS_HELD_FOR_SPACE =
  'Some recordings were not downloaded because this device is low on storage.'
export const KEEP_OFFLINE_HELP =
  'Your recordings are always saved to your account and show up on every device you sign in on. A recording is kept on this device once you play it here. Turn this on to download every recording ahead of time, so all of them play even with no signal.'

/** Settings group names, which are also the settings pages' titles. */
export const ACCOUNT = 'Account'
export const TUNES = 'Tunes'
export const RECORDINGS_SETTINGS = 'Recordings'
export const INSTRUMENTS = 'Instruments'
export const NEW_TUNES = 'New tunes'
/** The Recordings page's group for the audio kept on this device. */
export const DOWNLOADS = 'Downloads'
export const APPEARANCE = 'Appearance'
export const TUNER_SETTINGS_TITLE = 'Tuner'
export const REFERENCE_PITCH = 'Reference A4 pitch'
export const LOWER_REFERENCE_PITCH = 'Lower Reference Pitch'
export const RAISE_REFERENCE_PITCH = 'Raise Reference Pitch'

/** How the reference pitch reads on its own, such as A4 = 442 Hz. */
export const a4Label = (hz: number) => `A4 = ${hz} Hz`
/** The reference pitch beside a label that already names A4, such as 442 Hz. */
export const a4Value = (hz: number) => `${hz} Hz`
export const SYNC = 'Sync'
export const SYNC_AND_STORAGE = 'Sync and Storage'
export const IMPORT_AND_EXPORT = 'Import and Export'
/** The Settings root's ways to get the app: the App Store and the browser's install prompt. */
export const GET_THE_APP = 'Get the App'
export const APP_STORE = 'App Store'
export const INSTALL_CROSSTUNE = 'Install Crosstune'
export const DOWNLOAD_ON_APP_STORE = 'Download on the App Store'
export const CROSSTUNE_FOR_IPHONE = 'Crosstune for iPhone'
export const GET_THE_APP_LINE = 'Get the app for a better experience.'
export const SCAN_FOR_IPHONE = "Scan with your iPhone's camera to get the app."
export const APP_STORE_QR = 'QR code for Crosstune on the App Store'

export const IMPORT_HEADER = 'Import'
export const IMPORT_HELP =
  'Add many tunes at once. You will get a chance to review before Crosstune adds them.'
export const MORE_INFO = 'More Info'
export const READ_LISTS_WITH_AI = 'Read Lists with AI'
export const READ_LISTS_WITH_AI_HELP =
  "Crosstune sends photos and lists it can't read on this device to Anthropic, an AI company. If you are under 18, ask a parent or guardian first."
export const EXPORT_HEADER = 'Export'
export const EXPORT_HELP =
  'Save your tunes, recordings, and scans to your device in a single zip file.'

export const USAGE_DATA_TITLE = 'Share Usage Data'
export const USAGE_DATA_HELP =
  'Sends which features you use, never your tunes, notes, or recordings.'

export const aboutLine = (version: string) => `Crosstune ${version}`

/** The link to the licenses of the open source code in the app. */
export const ACKNOWLEDGEMENTS = 'Acknowledgements'

export const SETTINGS_CATEGORIES = 'Settings categories'

export const SAVED_LOCATIONS_HELP =
  'Locations you have named. A recording made at one shows its name instead of its address.'
export const SAVED_LOCATIONS_EMPTY_HINT = `Open a recording's location and choose "${NAME_LOCATION_TITLE}", or pick a nearby location.`
export const SAVED_LOCATION_NAME_LABEL = 'Name'
export const SAVED_LOCATION_NAME_HELP = 'Recordings at this location show this name.'
export const SAVED_LOCATION_RECORDINGS = 'Recordings'
export const DELETE_LOCATION = 'Delete Location'
export const DELETE_LOCATION_MESSAGE =
  'Its recordings keep their location and show their street address.'
export const LOCATION_GONE = 'Location not found'
export const MOVE_RECORDINGS = 'Move Recordings…'
export const MOVE_ONLY = 'Move Only'
export const MOVE_AND_DELETE_LOCATION = 'Move and Delete Location'

export const moveRecordingsHelp = (count: number) =>
  count === 1
    ? 'Moves its recording to another saved location.'
    : `Moves all ${countRecordings(count)} to another saved location.`

/** `Move 5 Recordings` */
export const moveRecordingsTitle = (count: number) => `Move ${countRecordingsTitleCase(count)}`

export const chooseLocationHelp = (count: number) =>
  `Choose the location to move ${count === 1 ? 'it' : 'them'} to.`

/** `Move 5 recordings to "Grange Hall"?` */
export const moveRecordingsQuestion = (count: number, to: string) =>
  `Move ${countRecordings(count)} to "${to}"?`

export const moveRecordingsMessage = (count: number, from: string, to: string) =>
  `${count === 1 ? 'It' : 'They'} will show the name "${to}". You can also delete "${from}", which will have no recordings.`

/** `Delete "Town Hall"?` */
export const deleteLocationTitle = (name: string) => `Delete "${name}"?`
