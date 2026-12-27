import { useEffect, useState, type DragEvent } from 'react'
import { useLatest } from './useLatest'

export interface FileDrop {
  /** True while files are dragged over the target, to outline it. */
  over: boolean
  handlers: {
    onDragEnter?: (event: DragEvent) => void
    onDragOver?: (event: DragEvent) => void
    onDragLeave?: (event: DragEvent) => void
    onDrop?: (event: DragEvent) => void
  }
}

const carriesFiles = ({ dataTransfer }: { dataTransfer: DataTransfer | null }) =>
  dataTransfer?.types.includes('Files') ?? false

/**
 * Makes an element take files dropped on it, handing them to `onFiles`. Without `onFiles` it
 * takes nothing, so a drop there falls to the browser as before.
 */
export function useFileDrop(onFiles?: (files: File[]) => void): FileDrop {
  const [over, setOver] = useState(false)
  if (!onFiles) return { over: false, handlers: {} }
  return {
    over,
    handlers: {
      onDragEnter: (event) => {
        if (carriesFiles(event)) setOver(true)
      },
      onDragOver: (event) => {
        if (!carriesFiles(event)) return
        // Without this the browser refuses the drop, and opens the file in the tab instead.
        event.preventDefault()
        event.dataTransfer.dropEffect = 'copy'
        setOver(true)
      },
      onDragLeave: (event) => {
        // Crossing into a child fires leave on the parent too, so only a pointer that lands
        // outside the target has left it. A child removed mid-drag never fires its own leave,
        // which rules out counting enters against leaves.
        const into = event.relatedTarget
        if (into instanceof Node && event.currentTarget.contains(into)) return
        setOver(false)
      },
      onDrop: (event) => {
        if (!carriesFiles(event)) return
        event.preventDefault()
        setOver(false)
        onFiles([...event.dataTransfer.files])
      },
    },
  }
}

/**
 * Take files dropped anywhere in the window while `isActive`, also over a sheet or a dialog, so a
 * drop that misses its target never opens the file in place of the app. Return whether files are
 * dragged over the window now.
 */
export function useWindowFileDrop(isActive: boolean, onFiles: (files: File[]) => void): boolean {
  const [over, setOver] = useState(false)
  const onFilesRef = useLatest(onFiles)
  useEffect(() => {
    if (!isActive) return
    const listening = new AbortController()
    const listen = <Type extends 'dragover' | 'dragleave' | 'drop'>(
      type: Type,
      listener: (event: WindowEventMap[Type]) => void,
    ) => window.addEventListener(type, listener, { signal: listening.signal })
    listen('dragover', (event) => {
      if (!event.dataTransfer || !carriesFiles(event)) return
      event.preventDefault()
      event.dataTransfer.dropEffect = 'copy'
      setOver(true)
    })
    listen('dragleave', (event) => {
      // Moving between elements names the next one. Leaving the window names none.
      if (event.relatedTarget === null) setOver(false)
    })
    listen('drop', (event) => {
      if (!event.dataTransfer || !carriesFiles(event)) return
      event.preventDefault()
      setOver(false)
      onFilesRef.current([...event.dataTransfer.files])
    })
    return () => {
      listening.abort()
      setOver(false)
    }
  }, [isActive, onFilesRef])
  return over
}
