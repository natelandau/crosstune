import { motion, useReducedMotionConfig } from 'motion/react'
import { WALKTHROUGH_MOTION } from '../../../theme/motion'
import { KeyPill } from '../../../ui/KeyPill'
import { StatusGlyph } from '../../../ui/StatusGlyph'
import { LINKED_TUNE_LABEL } from '../../recording/recordingPageCopy'
import { keyModeLabel } from '../../tune/keyMode'
import { FEATURED_TUNE } from '../sample'

/** A check mark's stroke in a 12 by 12 box, from its short arm to the tip of its long arm. */
const CHECK_STROKE = 'M0 7.2L4.2 10.8L12 1.2'

/** The check in its accent disc. The disc springs in, then the check draws itself. */
function CheckMark({ isLinked }: { isLinked: boolean }) {
  const reduceMotion = useReducedMotionConfig() ?? false
  const { spring, draw, stagger, checkDiscStartScale } = WALKTHROUGH_MOTION
  return (
    <motion.span
      className="bg-accent-fill grid size-[22px] shrink-0 place-items-center rounded-full"
      initial={false}
      animate={{
        opacity: isLinked ? 1 : 0,
        scale: isLinked || reduceMotion ? 1 : checkDiscStartScale,
      }}
      transition={reduceMotion ? { duration: 0 } : spring}
    >
      <svg viewBox="0 0 12 12" className="size-3 overflow-visible">
        <motion.path
          d={CHECK_STROKE}
          fill="none"
          className="stroke-on-accent-fill"
          strokeWidth={1.8}
          strokeLinecap="round"
          strokeLinejoin="round"
          initial={false}
          animate={{ pathLength: isLinked ? 1 : 0 }}
          transition={
            reduceMotion ? { duration: 0 } : { duration: draw, ease: 'linear', delay: stagger }
          }
        />
      </svg>
    </motion.span>
  )
}

/**
 * The recording's linked tune: the followed tune's status, name, and key. Once linked it takes
 * the accent's outline and tint, and a check mark draws itself.
 */
export function LinkedTuneRow({ isLinked }: { isLinked: boolean }) {
  const reduceMotion = useReducedMotionConfig() ?? false
  const { stateChange } = WALKTHROUGH_MOTION
  return (
    <div className="flex flex-col gap-1.5 px-3 pt-2.5 pb-3">
      <span className="t-caption text-secondary">{LINKED_TUNE_LABEL}</span>
      <div
        data-testid="walkthrough-linked-tune"
        data-state={isLinked ? 'chosen' : 'unchosen'}
        className="relative isolate flex items-center gap-2.5 px-3 py-2.5"
      >
        {/* The fill turns from the surface to the tint as the outline draws, all on one change. */}
        {[
          { look: 'bg-surface', shown: !isLinked },
          { look: 'bg-tint-subtle', shown: isLinked },
          { look: 'border-accent border-[1.5px]', shown: isLinked },
        ].map(({ look, shown }) => (
          <motion.span
            key={look}
            className={`${look} pointer-events-none absolute inset-0 -z-10 rounded-(--radius-walkthrough-row)`}
            initial={false}
            animate={{ opacity: shown ? 1 : 0 }}
            transition={reduceMotion ? { duration: 0 } : stateChange}
          />
        ))}
        <StatusGlyph status={FEATURED_TUNE.status} />
        <span className="t-body text-primary min-w-0 flex-1 truncate font-semibold">
          {FEATURED_TUNE.name}
        </span>
        <KeyPill
          value={FEATURED_TUNE.key}
          suffix={keyModeLabel(FEATURED_TUNE.key, FEATURED_TUNE.mode).suffix}
          compact
        />
        <CheckMark isLinked={isLinked} />
      </div>
    </div>
  )
}
