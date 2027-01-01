import Dexie from 'dexie'
import {
  LINK_NOT_FOUND,
  LIST_NOT_FOUND,
  PLACE_NOT_FOUND,
  RECORDING_NOT_FOUND,
  TUNE_NOT_FOUND,
  TUNE_NOT_IN_LIST,
} from './messages'

const ROW_GONE: ReadonlySet<string> = new Set([
  TUNE_NOT_FOUND,
  LIST_NOT_FOUND,
  TUNE_NOT_IN_LIST,
  LINK_NOT_FOUND,
  RECORDING_NOT_FOUND,
  PLACE_NOT_FOUND,
])

/**
 * Whether a command failed for a reason that is no defect, so error reports leave it out: its row
 * was deleted meanwhile, here or on another device, or signing out closed the database under it.
 */
export function isExpectedFailure(error: unknown): boolean {
  if (error instanceof Dexie.DatabaseClosedError) return true
  return error instanceof Error && ROW_GONE.has(error.message)
}
