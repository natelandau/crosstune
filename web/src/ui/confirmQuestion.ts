/**
 * A choice a confirmation offers beside its action, such as also deleting a tune's recordings.
 * It starts unchecked, and checking it renames the action and rewrites the message.
 */
export interface ConfirmOption {
  /** The checkbox's label: Also Delete Its 3 Recordings. */
  label: string
  /** The confirming button's label while the option is checked. */
  selectedAction: string
  /** The message while the option is checked. */
  selectedMessage: string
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
  /** Whether the option was checked when the action was chosen; false when declined. */
  optionSelected: boolean
}
