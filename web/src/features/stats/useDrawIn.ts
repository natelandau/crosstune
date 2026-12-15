import { createContext, useContext, useLayoutEffect, useRef } from 'react'
import type { RefObject } from 'react'
import {
  animate,
  motionValue,
  useInView,
  useMotionValue,
  useMotionValueEvent,
  useReducedMotionConfig,
  useTransform,
  type MotionValue,
} from 'motion/react'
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
 * its charts grow from zero the first time the card enters the view, and never again. Holds 1
 * from the start under reduced motion. A motion value, so the draw-in renders nothing per frame.
 */
export function useDrawIn(ref: RefObject<Element | null>): MotionValue<number> {
  const reduceMotion = useReducedMotion()
  const inView = useInView(ref, { once: true })
  const progress = useMotionValue(reduceMotion ? 1 : 0)
  useLayoutEffect(() => {
    // Drawn in for good under reduced motion, so turning it off later never redraws from 0.
    if (reduceMotion) {
      progress.set(1)
      return
    }
    if (!inView || progress.get() === 1) return
    const animation = animate(progress, 1, DRAW_TRANSITION)
    return () => animation.stop()
  }, [inView, reduceMotion, progress])
  return progress
}

const DRAWN_IN = motionValue(1)

/** Each card's draw-in progress, for the numbers and charts inside it. 1 outside a card. */
export const DrawInContext = createContext<MotionValue<number>>(DRAWN_IN)

/** The draw-in progress of the card this renders in. */
export function useCardDrawIn(): MotionValue<number> {
  return useContext(DrawInContext)
}

const mix = (from: number, to: number, t: number) => from + (to - from) * t

/**
 * Values that move from what they showed to `targets` whenever `targets` change, such as a
 * chart's bars on a new period. Starts at `targets`; a value with nothing before it moves from 0.
 * Moves at once under reduced motion.
 */
export function useTweenedValues(targets: readonly number[]): MotionValue<readonly number[]> {
  const reduceMotion = useReducedMotion()
  const shown = useMotionValue(targets)
  const key = targets.join(' ')
  const targetsRef = useLatest(targets)
  useLayoutEffect(() => {
    const to = targetsRef.current
    const from = shown.get()
    if (from.join(' ') === to.join(' ')) return
    // Kept current under reduced motion, so turning it off later never moves from stale values.
    if (reduceMotion) {
      shown.set(to)
      return
    }
    const animation = animate(0, 1, {
      ...DRAW_TRANSITION,
      onUpdate: (t) => shown.set(to.map((value, i) => mix(from[i] ?? 0, value, t))),
    })
    return () => animation.stop()
  }, [key, reduceMotion, shown, targetsRef])
  return shown
}

/**
 * `targets` as a chart draws them: each moving as `useTweenedValues` moves it, and scaled by
 * `drawIn`, the draw-in of the card this renders in unless given.
 */
export function useDrawnValues(
  targets: readonly number[],
  drawIn?: MotionValue<number>,
): MotionValue<readonly number[]> {
  const cardDrawIn = useCardDrawIn()
  const progress = drawIn ?? cardDrawIn
  const tweened = useTweenedValues(targets)
  return useTransform((): readonly number[] => tweened.get().map((value) => value * progress.get()))
}

/**
 * Keeps the `name` attribute of the element at `ref` at `value` as it moves, with no render per
 * frame, for an SVG attribute Motion cannot animate itself. Returns the value to render with.
 */
export function useLiveAttribute<T extends string | number>(
  ref: RefObject<Element | null>,
  name: string,
  value: MotionValue<T>,
): T {
  useMotionValueEvent(value, 'change', (latest) => ref.current?.setAttribute(name, String(latest)))
  return value.get()
}

function fadeIn(element: Element | null | undefined): void {
  element?.animate({ opacity: [0, 1] }, { duration: DURATION.base * 1000, easing: EASE_CSS })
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
    fadeIn(ref.current)
  }, [ref, value, reduceMotion])
}

/**
 * Fades the element in as it appears under reduced motion, standing in for a chart that draws
 * in as it opens.
 */
export function useFadeInOnMount(ref: RefObject<Element | null>): void {
  const reduceMotion = useReducedMotion()
  const reduceMotionRef = useLatest(reduceMotion)
  useLayoutEffect(() => {
    if (reduceMotionRef.current) fadeIn(ref.current)
  }, [ref, reduceMotionRef])
}
