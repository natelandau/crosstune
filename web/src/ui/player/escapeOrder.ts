export type EscapeState = { renaming: boolean; editingLoops: boolean; repeating: boolean }

export type EscapeAction = 'cancelRename' | 'leaveLoopEditing' | 'stopRepeating' | 'close'

/** Picks what Escape undoes first, innermost state first, so one key press never skips a layer. */
export function escapeAction(state: EscapeState): EscapeAction {
  if (state.renaming) return 'cancelRename'
  if (state.editingLoops) return 'leaveLoopEditing'
  if (state.repeating) return 'stopRepeating'
  return 'close'
}
