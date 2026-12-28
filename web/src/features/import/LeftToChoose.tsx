import { useState } from 'react'
import { leftToChooseText, NOTHING_LEFT_TO_CHOOSE } from './importCopy'

/** Says how many answers the page waits for, and for a screen reader also that none is left. */
export function LeftToChoose({ count }: { count: number }) {
  const [wasAsked, setWasAsked] = useState(count > 0)
  if (count > 0 && !wasAsked) setWasAsked(true)
  return (
    // It stays on the page with no text, as a screen reader hears only a change to it.
    <p role="status" className={count > 0 ? 't-secondary text-secondary' : 'sr-only'}>
      {count > 0 ? leftToChooseText(count) : wasAsked && NOTHING_LEFT_TO_CHOOSE}
    </p>
  )
}
