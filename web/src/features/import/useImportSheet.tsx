import { useEffect, useState, type ReactNode } from 'react'
import { loadAhead } from '../../platform/loadAhead'
import { SOMETHING_WENT_WRONG } from '../../ui/useAction'
import { useLatest } from '../../ui/useLatest'
import type { ImportEntry } from '../../usage/events'
import type { ImportSheet as ImportSheetComponent } from './ImportSheet'
import { loadImportSheet } from './loadImportSheet'

/**
 * The import for a screen that offers it, whose code loads on demand. It loads ahead while the
 * screen shows its button (`isOffered`), so a press rarely waits.
 *
 * Give the promise of `open` to the button, which shows the wait. It rejects with words to show
 * when the code does not load, and the next press tries again.
 */
export function useImportSheet(
  entry: ImportEntry,
  isOffered: boolean,
): { open: () => Promise<void>; sheet: ReactNode } {
  const [ImportSheet, setImportSheet] = useState<typeof ImportSheetComponent | null>(null)
  const [isOpen, setIsOpen] = useState(false)
  const isOfferedRef = useLatest(isOffered)

  useEffect(() => {
    if (isOffered) void loadAhead([loadImportSheet])
  }, [isOffered])

  const open = async () => {
    let loaded: typeof ImportSheetComponent
    try {
      loaded = await loadImportSheet()
    } catch (error) {
      console.warn('import: could not load its code; expected the chunk to import', error)
      throw new Error(SOMETHING_WENT_WRONG, { cause: error })
    }
    // The person can have gone to another page during the wait.
    if (!isOfferedRef.current) return
    setImportSheet(() => loaded)
    setIsOpen(true)
  }

  return {
    open,
    sheet: ImportSheet && (
      <ImportSheet open={isOpen} entry={entry} onClosed={() => setIsOpen(false)} />
    ),
  }
}
