/**
 * The messages a command rejects with, and the errors for a refusal that is expected. A leaf
 * module, so no command imports another for either.
 */
export const TUNE_NOT_FOUND = 'Tune not found'
export const LIST_NOT_FOUND = 'List not found'
export const TUNE_NOT_IN_LIST = 'Tune not found in list'
export const LINK_NOT_FOUND = 'Link not found'
export const RECORDING_NOT_FOUND = 'Recording not found'
export const PLACE_NOT_FOUND = 'Location not found'

/**
 * A command refused because its row was deleted meanwhile, here or on another device. Check for it
 * to treat that refusal as expected rather than as a defect.
 */
export class RowGoneError extends Error {
  /** @param message - One of the messages above, which says what is gone. */
  constructor(message: string) {
    super(message)
    this.name = 'RowGoneError'
  }
}

export const LIST_NAME_REQUIRED = 'A list needs a name'
export const PLACE_NAME_REQUIRED = 'A location needs a name'
export const LOOP_LIMIT = 'This recording has 100 loops.'
export const NO_ROOM = 'No room for a loop here.'

/** A loop that does not fit the recording. Check for it to show its message, which is for people. */
export class LoopRefusedError extends Error {
  constructor(message: typeof LOOP_LIMIT | typeof NO_ROOM) {
    super(message)
    this.name = 'LoopRefusedError'
  }
}

/** Split and Delete refusals the screens prevent, so no screen shows them. */
export const SPLIT_OPEN = 'This recording has a split still being cut'
export const SPLIT_INVALID = 'These cuts do not make a valid split'
export const RECORDING_HELD = 'A piece split from this recording still plays from its audio'
export const RECORDED_DATE_INVALID = 'A recorded date must be a valid date'
export const RECORDED_DATE_FUTURE = 'A recorded date cannot be in the future'
export const RECORDED_DATE_OFF_PERIOD = 'A partial recorded date starts its period at UTC midnight'
export const NOTHING_TO_IMPORT = 'Nothing to import'
