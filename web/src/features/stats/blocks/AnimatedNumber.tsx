import { useReducer, useRef } from 'react'
import { motion, useMotionValueEvent, useTransform, type MotionValue } from 'motion/react'
import { useDrawnValues, useFadeOnChange } from '../useDrawIn'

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
  drawIn?: MotionValue<number>
}) {
  const counted = useDrawnValues([value], drawIn)
  // The count writes its own text, so it renders nothing per frame.
  const shown = useTransform(() => format(Math.round(counted.get()[0] ?? 0)))
  const final = format(value)
  // One render when the count lands, to drop the copy assistive technology reads.
  const [, landed] = useReducer((count: number) => count + 1, 0)
  useMotionValueEvent(shown, 'change', (latest) => {
    if (latest === final) landed()
  })
  const ref = useRef<HTMLSpanElement>(null)
  useFadeOnChange(ref, value)
  return (
    <span ref={ref}>
      {shown.get() === final ? (
        final
      ) : (
        <>
          <motion.span aria-hidden>{shown}</motion.span>
          <span className="sr-only">{final}</span>
        </>
      )}
    </span>
  )
}
