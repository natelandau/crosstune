export const LINK_RECORDING_ITEM = 'Link Recording…'
export const LINK_RECORDING_TITLE = 'Link Recording'
export const NOT_LINKED = 'Not Linked'
export const LINKED_TO_OTHER_TUNES = 'Linked to Other Tunes'
export const MOVE = 'Move'
export const NO_RECORDINGS_TO_LINK =
  'No other recordings to link. Recordings you make or add show here.'
export const RECORDING_NOT_LINKED = 'The recording could not be added to this tune.'
export const RECORDING_NOT_UNLINKED = 'The recording could not be removed from this tune.'
export const linkedToLine = (tune: string) => `Linked to ${tune}`
export const movedFromLine = (tune: string) => `Moved from ${tune}`
export const moveToTuneTitle = (tune: string) => `Move to ${tune}?`
export const moveRecordingMessage = (tune: string) =>
  `This recording is linked to ${tune}. Moving it removes it from ${tune}.`
export const linkRecordingName = (row: string) => `Link ${row}`
export const unlinkRecordingName = (row: string, tune: string) => `Remove ${row} from ${tune}`
