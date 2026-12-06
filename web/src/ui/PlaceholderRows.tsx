import { motion, useInView, useReducedMotionConfig } from 'motion/react'
import { useRef } from 'react'
import { useDocumentVisible } from '../platform/visibility'
import { FIRST_RUN_MOTION, WALKTHROUGH_MOTION } from '../theme/motion'
import {
  emptyStatePartMotion,
  PLACEHOLDER_ROW_COUNT,
  type PlaceholderKind,
} from './emptyStateEntrance'

// A fixed recording's levels, as shares of the waveform's height, so every recording row matches.
const WAVEFORM_LEVELS = [
  0.3, 0.5, 0.8, 0.6, 0.4, 0.7, 1, 0.75, 0.5, 0.35, 0.6, 0.9, 0.65, 0.4, 0.3, 0.55, 0.85, 0.7, 0.45,
  0.6, 0.95, 0.7, 0.4, 0.3, 0.5, 0.65, 0.4, 0.25,
]

/** A rounded bar where a line of words goes. */
function Bar({ className }: { className: string }) {
  return (
    <span className="flex min-w-0 flex-1">
      <span className={`block max-w-full rounded-full ${className}`} />
    </span>
  )
}

function Waveform() {
  return (
    <span className="flex h-[1.125rem] w-full items-center justify-between">
      {WAVEFORM_LEVELS.map((level, index) => (
        <span
          key={index}
          className="bg-text-tertiary block w-0.5 rounded-full"
          style={{ height: `${Math.max(level * 100, 12)}%` }}
        />
      ))}
    </span>
  )
}

/** One faint row: the outline of a real row of `kind`, with bars where its words go. */
function PlaceholderRow({ kind }: { kind: PlaceholderKind }) {
  return (
    <div className="bg-surface flex w-full items-center gap-3 rounded-(--radius) px-4 py-3.5">
      {kind === 'tune' && (
        <>
          <span className="border-text-tertiary size-3.5 shrink-0 rounded-full border-[1.5px]" />
          <Bar className="h-2.5 w-[9.375rem] bg-(--border-strong)" />
          <span className="bg-field h-5 w-[1.625rem] shrink-0 rounded-(--radius-inner)" />
        </>
      )}
      {kind === 'list' && (
        <>
          <span className="bg-field size-[1.875rem] shrink-0 rounded-(--radius)" />
          <span className="flex min-w-0 flex-1 flex-col gap-1.5">
            <Bar className="h-2.5 w-[9.375rem] bg-(--border-strong)" />
            <Bar className="bg-field h-2 w-16" />
          </span>
        </>
      )}
      {kind === 'recording' && (
        <>
          <span className="bg-field size-[1.875rem] shrink-0 rounded-full" />
          <span className="flex min-w-0 flex-1 flex-col gap-1.5">
            <Bar className="h-2.5 w-[7.5rem] bg-(--border-strong)" />
            <Waveform />
          </span>
        </>
      )}
    </div>
  )
}

/**
 * Three faint rows shaped like the rows of `kind`, for an empty screen to show what its list will
 * hold. They rise in one after another once the screen has `settled`, then pulse in turn while
 * on screen and the tab is shown, and sink as the caller's `AnimatePresence` removes them. Under
 * reduced motion they show at rest, with no pulse. Hidden from assistive technology, which has
 * the title.
 */
export function PlaceholderRows({ kind, settled }: { kind: PlaceholderKind; settled: boolean }) {
  const reduceMotion = useReducedMotionConfig() ?? false
  const ref = useRef<HTMLDivElement>(null)
  const inView = useInView(ref)
  const documentVisible = useDocumentVisible()
  const isPulsing = settled && !reduceMotion && inView && documentVisible
  return (
    <div ref={ref} aria-hidden className="mb-4 flex w-full max-w-[22.5rem] flex-col gap-2">
      {Array.from({ length: PLACEHOLDER_ROW_COUNT }, (_, index) => (
        <motion.div
          key={index}
          {...emptyStatePartMotion({ order: index, settled, reduceMotion, sinksOnExit: true })}
        >
          <motion.div
            data-placeholder-row
            initial={false}
            animate={{
              opacity: isPulsing
                ? [FIRST_RUN_MOTION.placeholderRest, FIRST_RUN_MOTION.placeholderPeak]
                : FIRST_RUN_MOTION.placeholderRest,
            }}
            transition={
              isPulsing
                ? {
                    duration: FIRST_RUN_MOTION.placeholderPulse,
                    ease: WALKTHROUGH_MOTION.fadeEase,
                    repeat: Infinity,
                    repeatType: 'reverse',
                    delay: index * WALKTHROUGH_MOTION.stagger,
                  }
                : { duration: 0 }
            }
          >
            <PlaceholderRow kind={kind} />
          </motion.div>
        </motion.div>
      ))}
    </div>
  )
}
