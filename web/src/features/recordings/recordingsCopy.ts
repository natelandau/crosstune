import { countRecordings, formatCount, waitLabel } from '../../text/format'

export const NO_RECORDINGS_TITLE = 'No recordings yet'
export const NO_RECORDINGS_HINT = 'Use the record button to make one, or import an audio file.'
export const SEARCH_RECORDINGS = 'Search Recordings'
export const FILED_HEADER = 'Filed'
export const UNFILED_HEADER = 'Unfiled'
export const IMPORT_AUDIO = 'Import Audio Files'
export const STORAGE_USED = 'Storage used'
/** The name of a tune search row that files the recording under that tune. */
export const linkToTuneName = (title: string) => `Link to ${title}`
export const PLAYERS_LABEL = 'Players'
export const LOCATION_LABEL = 'Location'
export const NOTES_LABEL = 'Notes'
export const CLEAR_LOCATION = 'Clear Location'
export const NO_LOCATIONS_FOUND = 'No locations found'
export const NO_NEARBY_LOCATIONS = 'No nearby locations found.'
export const LOCATION_SEARCH_UNAVAILABLE = 'Location search is unavailable right now.'
export const LOCATION_SEARCH_OFFLINE = 'Location search needs a connection.'
/** Under the location field and on the recording settings while the browser denies location. */
export const LOCATION_ACCESS_OFF =
  'Location access is off, so new recordings don’t save where they were made. Allow location for this site in your browser’s settings.'
export const locationSearchBusy = (seconds: number) =>
  `Location search is busy. Try again in ${waitLabel(seconds)}.`

/** The location editor's sections and actions. */
export const CURRENT_LOCATION = 'Current'
export const NEARBY_LOCATIONS = 'Nearby'
export const SAVED_LOCATIONS = 'Saved Locations'
export const RECENT_LOCATIONS = 'Recent Locations'
export const NAME_THIS_LOCATION = 'Name This Location…'
/** The row for a place that is a saved location already, and the title of its rename. */
export const RENAME_THIS_LOCATION = 'Rename This Location'
export const OPEN_IN_MAPS = 'Open in Maps'
/** Naming the recording's spot as a saved location. */
export const NAME_LOCATION_TITLE = 'Name This Location'
export const SAVED_HERE = 'Saved here'
export const LOCATION_NAME_LABEL = 'Location name'
export const NAME_LOCATION_HELP = 'Recordings made here show this name.'
/** The name of a row that picks a location: the action label, then the row's lines. */
export const pickLocationName = (name: string, detail?: string | null) =>
  detail ? `Use ${name}, ${detail}` : `Use ${name}`

/** The More menu item, and the Quick Find command, that opens selection. */
export const SELECT_RECORDINGS = 'Select Recordings'
export const LINK_TO_TUNE = 'Link to Tune'
/** A number of recordings inside a control label, which takes title case: "3 Recordings". */
export const countRecordingsTitleCase = (n: number) =>
  n === 1 ? '1 Recording' : `${formatCount(n)} Recordings`
export const linkedRecordingsToast = (n: number, tune: string) =>
  `Linked ${countRecordings(n)} to ${tune}`
export const deleteRecordingsTitle = (n: number) => `Delete ${countRecordings(n)}?`
export const DELETE_RECORDINGS_SYNCED_NOTE = 'They are removed from every device.'
export const DELETE_RECORDINGS_UNSYNCED_NOTE =
  'Some have not been uploaded, so this cannot be undone.'
/** After the bulk delete's note, for the split parents the delete leaves. */
export const heldRecordingsLine = (k: number) =>
  k === 1
    ? '1 is still splitting and will stay.'
    : `${formatCount(k)} are still splitting and will stay.`

/** The control that shows the recordings a map cannot: "12 without a location". */
export const withoutLocationLabel = (n: number) => `${formatCount(n)} without a location`
/** The names a screen reader gives the control that changes how the recordings show. */
export const SHOW_RECORDINGS_AS = 'Show Recordings As'
export const LIST_VIEW = 'List'
export const MAP_VIEW = 'Map'
/** The map's message while no recording at all has a location. */
export const NO_LOCATIONS_TITLE = 'No locations yet'
export const NO_LOCATIONS_HINT =
  "Recordings with a location show here. Add one from a recording's page."
/** The name a screen reader gives the handle that makes a place's panel tall. */
export const EXPAND_PLACE_PANEL = 'Expand Panel'
export const ZOOM_IN = 'Zoom In'
export const ZOOM_OUT = 'Zoom Out'
/** The map's button for the device's position, and the name of the mark it puts there. */
export const SHOW_MY_LOCATION = 'Show My Location'
export const YOUR_LOCATION = 'Your location'
export const MAP_LOCATION_NOTE_TITLE = 'Show where you are'
export const MAP_LOCATION_NOTE_BODY =
  'Crosstune uses your location to move the map to you, and to save where you make each recording.'
/** On the map, after a press on its position button, while the browser denies location. */
export const MAP_LOCATION_ACCESS_OFF =
  'Location access is off. Allow location for this site in your browser’s settings.'
