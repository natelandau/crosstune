import { useState } from 'react'

/** The field an editor edits, and whether it shows or is on its way out. */
export interface ClosingEditor<Id> {
  id: Id
  open: boolean
}

/**
 * Opens an `AttributeEditor` for one field of several, and keeps that field after the editor
 * closes until its exit ends, so the closing surface still has a body. Pass `onOpenChange` and
 * `onClosed` to the editor, and render it only while `editor` is set.
 */
export function useClosingEditor<Id>() {
  const [editor, setEditor] = useState<ClosingEditor<Id> | null>(null)
  return {
    editor,
    open: (id: Id) => setEditor({ id, open: true }),
    onOpenChange: (open: boolean) => {
      if (!open) setEditor((now) => now && { ...now, open: false })
    },
    // An editor opened again before the exit ended stays.
    onClosed: () => setEditor((now) => (now?.open ? now : null)),
  }
}
