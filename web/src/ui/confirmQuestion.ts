import type { ActionTone } from './buttonTone'

/**
 * A second way to go ahead that a confirmation offers, such as deleting a tune with its
 * recordings. It shows as a button under the first action.
 */
export interface ConfirmOption {
  /** The button's label, which says all it does: Delete Tune and 3 Recordings. */
  action: string
  /** The question's own tone by default. */
  tone?: ActionTone
}

/** What a confirmation asks; `useConfirm` accepts at least this. */
export interface ConfirmQuestion {
  title: string
  message: string
  /** The confirming button's label, a bare action label: Delete. */
  action: string
  /** Shown only by `useConfirmWithOption`; `useConfirm` leaves it out. */
  option?: ConfirmOption
  /** Aborted when the question no longer applies. An app that can withdraw an open dialog does,
   * answering no; one that cannot ignores it. */
  signal?: AbortSignal
}

/** How a confirmation with an option was answered. */
export interface ConfirmAnswer {
  confirmed: boolean
  /** Whether the option went ahead rather than the first action; false when declined. */
  optionChosen: boolean
}
