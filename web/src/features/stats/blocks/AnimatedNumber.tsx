import { useRef } from 'react'
import { useCardDrawIn, useFadeOnChange, useTweenedNumber } from '../useDrawIn'

/**
 * A number that counts up from zero as its card draws in, and from the old value to the new one
 * when it changes. Assistive technology reads only the final value, never a number on the way.
 * Pass `drawIn` for a number outside a stats card.
 */
export function AnimatedNumber({
  value,
  format,
  drawIn,
}: {
  value: number
  format: (value: number) => string
  drawIn?: number
}) {
  const cardDrawIn = useCardDrawIn()
  const tweened = useTweenedNumber(value) * (drawIn ?? cardDrawIn)
  const ref = useRef<HTMLSpanElement>(null)
  useFadeOnChange(ref, value)
  const final = format(value)
  const shown = format(Math.round(tweened))
  return (
    <span ref={ref}>
      {shown === final ? (
        final
      ) : (
        <>
          <span aria-hidden>{shown}</span>
          <span className="sr-only">{final}</span>
        </>
      )}
    </span>
  )
}
