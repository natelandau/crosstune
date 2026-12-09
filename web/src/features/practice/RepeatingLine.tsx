import { X } from 'lucide-react'
import { IconButton } from '../../ui/IconButton'
import { REPEATING, STOP_REPEATING } from '../player/transportCopy'

/**
 * `Repeating B part` in the loop's color above the transport, with a button that stops the
 * loop so the whole recording plays.
 */
export function RepeatingLine({
  name,
  color,
  onStop,
}: {
  name: string
  /** The loop color slot, `0` to `5`. */
  color: string
  onStop: () => void
}) {
  return (
    <div
      data-color={color}
      // A pill while the name fits one line. A longer name wraps between words, under corners
      // that stay a pill's rather than growing with the height.
      className="loop-color t-secondary flex min-h-(--size-regular) max-w-full items-center gap-1 rounded-[calc(var(--size-regular)/2)] bg-(--loop-tint) ps-3 font-semibold text-(--loop)"
    >
      <span className="min-w-0 overflow-x-hidden py-1 text-ellipsis">{REPEATING(name)}</span>
      <IconButton
        size="compact"
        glyph={<X aria-hidden className="size-4 text-(--loop)" />}
        label={STOP_REPEATING}
        onPress={onStop}
      />
    </div>
  )
}
