import { createContext, useContext, useEffect, useLayoutEffect, useRef, useState } from 'react'
import type { RefObject } from 'react'
import { animate, useInView, useReducedMotionConfig } from 'motion/react'
import { DURATION, EASE, EASE_CSS } from '../../theme/motion'
import { useLatest } from '../../ui/useLatest'

/** The one transition of every stats chart. */
export const DRAW_TRANSITION = { duration: DURATION.chartDraw, ease: EASE } as const

/** The same transition as a CSS value, for a color that changes with a chart's bars. */
export const DRAW_TRANSITION_CSS = `var(--dur-chart-draw) ${EASE_CSS}`

function useReducedMotion(): boolean {
  return useReducedMotionConfig() ?? false
}

/**
 * How far a card has drawn in, from 0 to 1. Call it once per card, so its numbers count up and
 * its charts grow from zero the first time the card enters the view, and never again. Returns 1
 * at once under reduced motion.
 */
export function useDrawIn(ref: RefObject<Element | null>): number {
  const reduceMotion = useReducedMotion()
  const inView = useInView(ref, { once: true })
  const [progress, setProgress] = useState(0)
  // Drawn in for good under reduced motion, so turning it off later never redraws from 0.
  if (reduceMotion && progress !== 1) setProgress(1)
  const progressRef = useLatest(progress)
  useEffect(() => {
    if (!inView || reduceMotion || progressRef.current === 1) return
    const animation = animate(progressRef.current, 1, {
      ...DRAW_TRANSITION,
      onUpdate: setProgress,
    })
    return () => animation.stop()
  }, [inView, reduceMotion, progressRef])
  return reduceMotion ? 1 : progress
}

/** Each card's draw-in progress, for the numbers and charts inside it. 1 outside a card. */
export const DrawInContext = createContext(1)

/** The draw-in progress of the card this renders in. */
export function useCardDrawIn(): number {
  return useContext(DrawInContext)
}

const mix = (from: number, to: number, t: number) => from + (to - from) * t

/**
 * Values that move from what they showed to `targets` whenever `targets` change, such as a
 * chart's bars on a new period. A value with nothing before it starts from 0. Returns `targets`
 * at once under reduced motion.
 */
export function useTweenedValues(targets: readonly number[]): readonly number[] {
  const reduceMotion = useReducedMotion()
  const [shown, setShown] = useState(targets)
  const key = targets.join(' ')
  // Kept current under reduced motion, so turning it off later never moves from stale values.
  if (reduceMotion && shown.join(' ') !== key) setShown(targets)
  const shownRef = useLatest(shown)
  const targetsRef = useLatest(targets)
  useEffect(() => {
    const to = targetsRef.current
    const from = shownRef.current
    if (reduceMotion || from.join(' ') === to.join(' ')) return
    const animation = animate(0, 1, {
      ...DRAW_TRANSITION,
      onUpdate: (t) => setShown(to.map((value, i) => mix(from[i] ?? 0, value, t))),
    })
    return () => animation.stop()
  }, [key, reduceMotion, shownRef, targetsRef])
  return reduceMotion ? targets : shown
}

/** A number that counts from the value it showed to `target` whenever `target` changes. */
export function useTweenedNumber(target: number): number {
  return useTweenedValues([target])[0] ?? target
}

/**
 * Fades the element in each time `value` changes under reduced motion, the change that stands
 * in for the moves of a chart or the count of a number. The first value shows with no fade.
 */
export function useFadeOnChange(ref: RefObject<Element | null>, value: unknown): void {
  const shownValue = useRef(value)
  const reduceMotion = useReducedMotion()
  useLayoutEffect(() => {
    if (Object.is(shownValue.current, value)) return
    shownValue.current = value
    if (!reduceMotion) return
    ref.current?.animate({ opacity: [0, 1] }, { duration: DURATION.base * 1000, easing: EASE_CSS })
  }, [ref, value, reduceMotion])
}
