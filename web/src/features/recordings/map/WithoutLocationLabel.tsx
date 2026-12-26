import { ChevronRight } from 'lucide-react'
import { withoutLocationLabel } from '../recordingsCopy'

/** The label of a button that leads from the map to the recordings it cannot show. */
export function WithoutLocationLabel({ count, className }: { count: number; className: string }) {
  return (
    <span className={`flex items-center gap-1 ${className}`}>
      {withoutLocationLabel(count)}
      <ChevronRight className="text-secondary size-4 shrink-0" aria-hidden />
    </span>
  )
}
