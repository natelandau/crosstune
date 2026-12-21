import { Check } from 'lucide-react'
import { useStampedDensity } from '../platform/density'

/**
 * Shows whether a list row is part of a selection: a square checkbox for a pointer, a circle for
 * touch. Hidden from screen readers, since the row itself says whether it is selected.
 */
export function SelectionMark({ isSelected }: { isSelected: boolean }) {
  const shape =
    useStampedDensity() === 'touch'
      ? 'size-[1.375rem] rounded-full'
      : 'size-4 rounded-(--radius-item)'
  return (
    <span
      aria-hidden
      className={`box-border inline-flex shrink-0 items-center justify-center border-[1.5px] ${shape} ${
        isSelected
          ? 'border-accent-fill bg-accent-fill text-on-accent-fill'
          : 'text-secondary border-current'
      }`}
    >
      {isSelected && (
        // Forced colors drop the fill, so there the check alone tells the two apart.
        <Check className="size-[75%] forced-colors:text-[CanvasText]" strokeWidth={3.5} />
      )}
    </span>
  )
}
