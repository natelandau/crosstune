/** The messages a command rejects with. A leaf module, so no command imports another for a string. */
export const TUNE_NOT_FOUND = 'Tune not found'
export const LIST_NOT_FOUND = 'List not found'
export const TUNE_NOT_IN_LIST = 'Tune not found in list'
export const LINK_NOT_FOUND = 'Link not found'
export const RECORDING_NOT_FOUND = 'Recording not found'
export const PLACE_NOT_FOUND = 'Location not found'

const ROW_GONE: ReadonlySet<string> = new Set([
  TUNE_NOT_FOUND,
  LIST_NOT_FOUND,
  TUNE_NOT_IN_LIST,
  LINK_NOT_FOUND,
  RECORDING_NOT_FOUND,
  PLACE_NOT_FOUND,
])

/** Whether a command refused because its row was deleted meanwhile, here or on another device. */
export function isRowGone(error: unknown): boolean {
  return error instanceof Error && ROW_GONE.has(error.message)
}

export const LIST_NAME_REQUIRED = 'A list needs a name'
export const PLACE_NAME_REQUIRED = 'A location needs a name'
export const LOOP_LIMIT = 'This recording has 100 loops.'
export const NO_ROOM = 'No room for a loop here.'
/** Split and Delete refusals the screens prevent, so no screen shows them. */
export const SPLIT_OPEN = 'This recording has a split still being cut'
export const SPLIT_INVALID = 'These cuts do not make a valid split'
export const RECORDING_HELD = 'A piece split from this recording still plays from its audio'
export const RECORDED_DATE_INVALID = 'A recorded date must be a valid date'
export const RECORDED_DATE_FUTURE = 'A recorded date cannot be in the future'
export const RECORDED_DATE_OFF_PERIOD = 'A partial recorded date starts its period at UTC midnight'
export const NOTHING_TO_IMPORT = 'Nothing to import'
