import type { RefObject } from 'react'

/**
 * The browser's own file picker, which cannot be styled. It hides behind a button that names it,
 * out of the tab order and the tree, and opens only when the button clicks it.
 */
export function FileInput({
  ref,
  onFiles,
  ...picker
}: {
  ref: RefObject<HTMLInputElement | null>
  /** The file types to offer, as in the `accept` attribute. */
  accept: string
  onFiles: (files: File[]) => void
  multiple?: boolean
  /** Opens the camera, where there is one. */
  capture?: 'environment'
}) {
  return (
    <input
      ref={ref}
      type="file"
      hidden
      aria-hidden
      tabIndex={-1}
      {...picker}
      onChange={(event) => {
        const files = [...(event.target.files ?? [])]
        // Without this, the same file cannot be chosen twice in a row.
        event.target.value = ''
        onFiles(files)
      }}
    />
  )
}
