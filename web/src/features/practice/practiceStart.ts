import { createContext, useContext } from 'react'

// Practice rendered outside a recording's page, as in a test of one control, has nothing to
// take up.
export const PracticeStartContext = createContext<() => void>(() => {})

/**
 * Call before a control on the recording's page plays it or changes how it plays: Play, Speed,
 * Pitch, Isolate, or a loop. While the player plays the page's recording as recorded, as a list
 * does, the page takes the playback over in place: any running list or tune ends, and the
 * recording's saved settings apply. Otherwise it does nothing.
 */
export function useStartPractice(): () => void {
  return useContext(PracticeStartContext)
}
