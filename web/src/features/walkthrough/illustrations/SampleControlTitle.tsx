import { useRef, type ReactNode } from 'react'
import { useFitsInRow } from './useFitsInRow'

/** The space between the title and its value while they share a line. */
const TITLE_GAP_PX = 8

/**
 * A drawn control's title leading its line, in the secondary color, with its value trailing.
 * When both do not fit on one line, the value drops under the title rather than truncating.
 */
export function SampleControlTitle({ title, children }: { title: string; children: ReactNode }) {
  const ref = useRef<HTMLDivElement>(null)
  const fits = useFitsInRow(ref, TITLE_GAP_PX)
  return (
    <div
      ref={ref}
      className={`t-caption flex font-semibold whitespace-nowrap ${fits ? 'items-center justify-between gap-2' : 'flex-col items-start gap-1.5'}`}
    >
      <span className="text-secondary shrink-0">{title}</span>
      <span className="flex shrink-0">{children}</span>
    </div>
  )
}
