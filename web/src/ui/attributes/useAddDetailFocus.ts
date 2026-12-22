import { useCallback, useRef, useState, type RefObject } from 'react'
import { useFocusAfterOverlay } from '../useFocusAfterOverlay'
import type { AttributeEditorFrame } from './AttributeEditor'
import type { useClosingEditor } from './useClosingEditor'

/** A shown row's button by its id, while it is on the page. */
export type RowButtonLookup = (id: string) => HTMLButtonElement | undefined

export interface AddDetailFocus<Id extends string> {
  /** Each row's button as it mounts and leaves. Stable across renders. */
  rowButtonRef: (id: string, button: HTMLButtonElement | null) => void
  /** Call as a menu item opens a detail's editor, so an earlier add moves no focus. */
  beginAdd: () => void
  /** Call as the add editor saves, so the detail's new row takes focus once it closes. */
  markAdded: (id: Id) => void
  /** Moves focus to the row of a detail added with no editor, such as one set by the menu. */
  focusAdded: (id: Id) => void
  /** Call once the add editor has closed. */
  onEditorClosed: () => void
}

/**
 * The focus rules of a Details box with Add Detail…, for a page that adds details from a menu:
 * a detail added from it takes focus on its new row, and a cleared detail whose row leaves with
 * focus on it hands focus to Add Detail…. A closing overlay hands focus back to its own trigger
 * first, so each move waits for it.
 * @param addTrigger The Add Detail… button, which the add editor is anchored on.
 * @param shownRows The ids of the rows shown, joined, so a move waits for a new row.
 * @param addedRow The button to focus for an added detail; its own row when left out.
 * @param fallback What takes focus while Add Detail… is off the page, as every detail is set.
 */
export function useAddDetailFocus<Id extends string>({
  addTrigger,
  shownRows,
  addedRow,
  fallback,
}: {
  addTrigger: RefObject<HTMLButtonElement | null>
  shownRows: string
  addedRow?: (id: Id, rowButton: RowButtonLookup) => HTMLElement | undefined
  fallback?: (rowButton: RowButtonLookup) => HTMLElement | undefined
}): AddDetailFocus<Id> {
  const added = useRef<Id | null>(null)
  const [focusRow, setFocusRow] = useState<Id | null>(null)
  const [focusAdd, setFocusAdd] = useState(false)
  const rowButtons = useRef(new Map<string, HTMLButtonElement>())
  const rowButton: RowButtonLookup = (id) => rowButtons.current.get(id)

  useFocusAfterOverlay(
    () =>
      focusRow === null
        ? null
        : addedRow
          ? addedRow(focusRow, rowButton)
          : rowButtons.current.get(focusRow),
    focusRow !== null,
    () => setFocusRow(null),
    shownRows,
  )
  useFocusAfterOverlay(
    () => addTrigger.current ?? fallback?.(rowButton),
    focusAdd,
    () => setFocusAdd(false),
  )

  const rowButtonRef = useCallback((id: string, button: HTMLButtonElement | null) => {
    if (button) {
      rowButtons.current.set(id, button)
      return
    }
    const gone = rowButtons.current.get(id)
    rowButtons.current.delete(id)
    if (!gone) return
    // A button only swapping its ref stays on the page, and keeps focus.
    const focused = document.activeElement
    if (!focused || focused === document.body) return
    queueMicrotask(() => {
      if (!gone.isConnected && !focused.isConnected) setFocusAdd(true)
    })
  }, [])

  return {
    rowButtonRef,
    beginAdd: () => {
      added.current = null
      setFocusRow(null)
    },
    markAdded: (id) => {
      added.current = id
    },
    focusAdded: (id) => {
      added.current = null
      setFocusRow(id)
    },
    onEditorClosed: () => {
      setFocusRow(added.current)
      added.current = null
    },
  }
}

/** The props of the editor Add Detail… opens, anchored on its button. */
export function useAddEditorFrame<Id>(
  addTrigger: RefObject<HTMLButtonElement | null>,
  adding: ReturnType<typeof useClosingEditor<Id>>,
  focus: Pick<AddDetailFocus<string>, 'onEditorClosed'>,
): Pick<AttributeEditorFrame, 'triggerRef' | 'isOpen' | 'onOpenChange' | 'onClosed'> {
  return {
    triggerRef: addTrigger,
    isOpen: adding.editor?.open ?? false,
    onOpenChange: adding.onOpenChange,
    onClosed: () => {
      adding.onClosed()
      focus.onEditorClosed()
    },
  }
}
