import { createElement, type ReactNode } from 'react'
import { MotionConfig, type Variants } from 'motion/react'

export const SPRING = { type: 'spring', stiffness: 400, damping: 36 } as const
export const EASE = [0.32, 0.72, 0, 1] as const
export const DURATION = {
  instant: 0.1,
  short: 0.15,
  base: 0.25,
  long: 0.35,
  chartDraw: 0.7,
} as const

/** `EASE` as a CSS easing, for the Web Animations API. */
export const EASE_CSS = `cubic-bezier(${EASE.join(', ')})`

/** The overshooting release curve, `--ease-pop` in CSS. */
export const EASE_POP_CSS = 'cubic-bezier(0.34, 1.56, 0.64, 1)'

/**
 * The spring as a CSS `linear()` easing over `DURATION.long`, for a transition CSS runs rather
 * than Motion. Sampled from the damped spring's step response, with mass 1 as Motion assumes.
 */
export function springEasing(steps = 24): string {
  const omega = Math.sqrt(SPRING.stiffness)
  const zeta = SPRING.damping / (2 * omega)
  const damped = omega * Math.sqrt(1 - zeta * zeta)
  const points: string[] = []
  for (let i = 0; i <= steps; i++) {
    const t = (i / steps) * DURATION.long
    const decay = Math.exp(-zeta * omega * t)
    const x =
      i === steps
        ? 1
        : 1 - decay * (Math.cos(damped * t) + ((zeta * omega) / damped) * Math.sin(damped * t))
    points.push(x.toFixed(4))
  }
  return `linear(${points.join(', ')})`
}

/** Applies the spring by default and turns transform animation off under reduced motion. */
export function AppMotion({ children }: { children: ReactNode }) {
  return createElement(MotionConfig, { reducedMotion: 'user', transition: SPRING }, children)
}

/** The shortest time the loading screen stays up once it shows, in ms. */
export const SPLASH_MINIMUM_MS = 800

/** When the loading screen of a device's first download says more, in ms. */
export const FIRST_DOWNLOAD_WAIT = {
  /** From the start until it says what is loading. */
  slowMs: 3000,
  /** With no new page, until it says the tunes could not load and offers another try. */
  failedMs: 20_000,
} as const

/** Timing for the animated empty screens and one-time tips a new account meets after the walkthrough. Durations in seconds unless named in ms. */
export const FIRST_RUN_MOTION = {
  /** How long a screen rests after the walkthrough closes before its animation starts, in ms. */
  settleDelayMs: 600,
  /** The resting opacity of a placeholder row's pulse. */
  placeholderRest: 0.35,
  /** The peak opacity of a placeholder row's pulse. */
  placeholderPeak: 0.7,
  /** The length of one placeholder pulse. */
  placeholderPulse: 1.2,
  /** The length of one pulse of an attention ring. */
  ringPulse: 1.2,
  /** How far, in px, an attention ring spreads past its control as it pulses. */
  ringSpread: 10,
  /** The opacity an attention ring starts each pulse at. */
  ringStartOpacity: 0.45,
  /** How long, in ms, a granted tip waits for its card to mount before another tip may show. */
  tipCardWaitMs: 1000,
  /** How far, in px, a row slides for the row's swipe reveal. */
  rowSlide: 148,
  /** How long to wait, in ms, before the row's swipe reveal slides the row. */
  rowSlideDelayMs: 800,
  /** How long, in ms, the row's swipe reveal holds the row open after sliding. */
  rowSlideHoldMs: 600,
  /** How many times the loop control's ring pulses. */
  loopPulseRepeats: 2,
  /** How many times the filters control's ring pulses. */
  filtersPulseRepeats: 3,
  /** How many times the record control's ring pulses. */
  recordPulseRepeats: 3,
} as const

/** The first-run walkthrough's timing, each the iOS app's value. Durations in seconds unless named in ms. */
export const WALKTHROUGH_MOTION = {
  /** How long the welcome screen shows before it fades into the first page. */
  welcomeShowingMs: 2000,
  /** The welcome screen's cross-fade into the first page. */
  welcomeFade: 0.5,
  /** How far, in px, a page slides in from as it arrives going forward. */
  pageSlide: 32,
  /** A long ease-out for a page or a piece arriving, so it decelerates into place. */
  arrival: 0.8,
  arrivalEase: [0.16, 1, 0.3, 1],
  /** A short ease-in for a page leaving, so it is gone before the next arrival settles. */
  departure: 0.3,
  departureEase: [0.5, 0, 0.75, 0],
  /** The cross-fade that replaces every page move under reduced motion. */
  reducedFade: 0.2,
  /** The ease-in-out of the welcome fade and the reduced-motion fade. */
  fadeEase: [0.42, 0, 0.58, 1],
  /** How far, in px, a row rises into place as it enters, such as the welcome mark. */
  rise: 10,
  /** The gap between one staggered row's entrance and the next. */
  stagger: 0.08,
  /** A quick spring for a drawn control changing state, such as a sample chip turning on. */
  stateChange: { type: 'spring', visualDuration: 0.2, bounce: 0.15 },
  /** How far, in px, a piece flies in from beside its card, such as a link row. */
  flyInDistance: 320,
  /** How far, in px, a tile rises from below its card as it flies in. */
  flyInRise: 260,
  /** How far, in px, a rising tile drifts sideways toward its corner of origin. */
  flyInDrift: 130,
  /** How far, in degrees, a rising tile is turned until it settles flat. */
  flyInTilt: 10,
  /** How often the drawn recorder's live waveform adds a bar, in ms. */
  liveLevelIntervalMs: 110,
  /** A drawn control pressing itself in: how far it shrinks, and the linear press. */
  pressScale: 0.9,
  press: { duration: 0.1, ease: 'linear' },
  /** The spring a pressed control returns on, and a check's disc springs in on. */
  spring: { type: 'spring', visualDuration: 0.3, bounce: 0.3 },
  /** How far the drawn map is zoomed in before it settles to rest. */
  mapSettleScale: 1.18,
  /** The map pin dropping onto its place, overshooting a little, from this far above it in px. */
  pinDrop: { type: 'spring', visualDuration: 0.6, bounce: 0.35 },
  pinDropHeight: 40,
  /** One pulse of the ring under the map pin, spreading as it fades, run `pulseRepeats` times. */
  ringPulse: 1.2,
  ringPulseEase: [0, 0, 0.58, 1],
  pulseRepeats: 3,
  /** How far the pin's ring spreads, as a multiple of its drawn size. */
  ringPulseScale: 2.4,
  /** The pin's ring as each pulse begins: its share of its drawn size, and its opacity. */
  ringRestScale: 0.3,
  ringRestOpacity: 0.6,
  /**
   * How far a recording dot fades at the middle of each pulse, as a share of full opacity. One
   * pulse runs `ringPulse`, eased in and out with `fadeEase`.
   */
  recordPulseFade: 0.6,
  /** A number that counts as it changes, such as a running timer's digits. */
  digitChange: { type: 'spring', visualDuration: 0.5, bounce: 0.15 },
  /** How small the linked tune's check disc starts before it springs to full size. */
  checkDiscStartScale: 0.5,
  /** A check mark drawing its stroke, at an even pace. */
  draw: 0.35,
  /** How far, in px, a control rises from below its place as it enters, such as the player's speed. */
  controlRise: 40,
  /**
   * How long the drawn playhead takes to cross its waveform at full speed. Shorter than the
   * recording it stands for, so the movement reads.
   */
  illustrationSweep: 7,
  /** How wide a loop's bracket starts, as a share of its full width, before it grows into place. */
  loopBracketStartScale: 0.2,
} as const

/**
 * When each step of a walkthrough illustration starts, in ms after its page shows, the iOS
 * app's values. Each page's choreography, changed here alone.
 */
export const WALKTHROUGH_STEP_TIMES_MS = {
  /** The key, the violin tuning, and the status filters turn on, then the tune left grows into its card. */
  keyAndTuning: [800, 2100, 3400, 4700],
  /** Recording starts, recording stops, then the linked tune is chosen. */
  recording: [900, 4200, 6000],
  /** The three controls rise in, then speed, pitch, and the loop. */
  practice: [400, 650, 900, 1900, 3000, 4100],
} as const

/**
 * A plain cross-fade between `hidden` and `shown`, with no delay, for a view whose staged motion
 * reduced motion replaces.
 */
export const REDUCED_FADE: Variants = {
  hidden: {
    opacity: 0,
    transition: { duration: WALKTHROUGH_MOTION.reducedFade, ease: WALKTHROUGH_MOTION.fadeEase },
  },
  shown: {
    opacity: 1,
    transition: { duration: WALKTHROUGH_MOTION.reducedFade, ease: WALKTHROUGH_MOTION.fadeEase },
  },
}

/**
 * Transitions between `hidden` and `shown` for a part that enters at once and leaves after a
 * short delay, so it outlasts a part that leaves first.
 */
export const ENTERS_FIRST_LEAVES_LAST = {
  hidden: { delay: DURATION.short, duration: DURATION.base, ease: EASE },
  shown: { duration: DURATION.base, ease: EASE },
} as const

/**
 * Transitions between `hidden` and `shown` for a part that leaves at once and enters after a
 * short delay, once a part leaving in its place has begun to go.
 */
export const LEAVES_FIRST_ENTERS_LAST = {
  hidden: { duration: DURATION.short, ease: EASE },
  shown: { delay: DURATION.short, duration: DURATION.base, ease: EASE },
} as const
