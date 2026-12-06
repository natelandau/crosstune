import type { LucideIcon } from 'lucide-react'
import { AnimatePresence, motion, useIsPresent, useReducedMotionConfig } from 'motion/react'
import type { ReactNode, Ref } from 'react'
import { useTextSize } from '../theme/appearance'
import {
  emptyStatePartMotion,
  PLACEHOLDER_ROW_COUNT,
  type PlaceholderKind,
} from './emptyStateEntrance'
import { useSettledAfterWalkthrough } from './firstRunSignal'
import { useSubheadingLevel, type HeadingLevel } from './headingLevel'
import { PlaceholderRows } from './PlaceholderRows'

const LAYOUT =
  'flex h-full min-h-48 flex-col items-center justify-center gap-2 px-6 py-8 text-center'
const ICON = 'text-secondary size-10'
const HINT = 't-secondary text-secondary max-w-sm'

interface EmptyStateProps {
  icon: LucideIcon
  title: string
  /** The title's heading level, one under the enclosing heading unless set. */
  headingLevel?: HeadingLevel
  hint?: string
  action?: ReactNode
  /** Fades in, since it took the place of content; see `useHadContent`. */
  arriving?: boolean
  /**
   * Draws faint rows of this kind in place of the icon, with an entrance once the walkthrough is
   * closed. Put the empty state in an `EmptyStateSlot` for its exit to play as content arrives.
   */
  placeholder?: PlaceholderKind
  /** The root element, for `AnimatePresence` to take it out of the layout as it leaves. */
  ref?: Ref<HTMLDivElement>
}

/**
 * Hold an empty state that content replaces, such as a screen's first item arriving, and play
 * its exit. Give the empty state a `key`. A no-match state, which a filter change replaces, goes
 * at once and needs no slot.
 */
export function EmptyStateSlot({ show, children }: { show: boolean; children: ReactNode }) {
  return (
    // The leaving empty state steps out of the layout and stops taking input, so the content
    // that replaces it shows at once.
    <AnimatePresence mode="popLayout">{show && children}</AnimatePresence>
  )
}

/** Fills its container and centers an icon, a title, and an optional hint and action. */
export function EmptyState(props: EmptyStateProps) {
  return props.placeholder ? (
    <EmptyStateWithPlaceholder {...props} placeholder={props.placeholder} />
  ) : (
    <StillEmptyState {...props} />
  )
}

function StillEmptyState({
  icon: Icon,
  title,
  hint,
  action,
  headingLevel,
  arriving = false,
}: EmptyStateProps) {
  const subheading = useSubheadingLevel()
  const Heading = `h${headingLevel ?? subheading}` as const
  return (
    <div className={`${LAYOUT} ${arriving ? 'arrive' : ''}`}>
      <Icon className={ICON} aria-hidden />
      <Heading className="t-heading">{title}</Heading>
      {hint && <p className={HINT}>{hint}</p>}
      {action && <div className="pt-2">{action}</div>}
    </div>
  )
}

function EmptyStateWithPlaceholder({
  icon: Icon,
  title,
  hint,
  action,
  headingLevel,
  arriving = false,
  placeholder,
  ref,
}: EmptyStateProps & { placeholder: PlaceholderKind }) {
  const isPresent = useIsPresent()
  const subheading = useSubheadingLevel()
  const Heading = motion[`h${headingLevel ?? subheading}`]
  const reduceMotion = useReducedMotionConfig() ?? false
  const settled = useSettledAfterWalkthrough()
  // The rows' small bars cannot grow with the text, so the icon returns at the large size.
  const showsRows = useTextSize() !== 'large'
  const firstTextOrder = showsRows ? PLACEHOLDER_ROW_COUNT : 1
  const part = (order: number) => emptyStatePartMotion({ order, settled, reduceMotion })
  return (
    <div
      ref={ref}
      inert={!isPresent}
      className={`${LAYOUT} ${arriving ? 'arrive' : ''} ${isPresent ? '' : 'pointer-events-none'}`}
    >
      {showsRows ? (
        <PlaceholderRows kind={placeholder} settled={settled} />
      ) : (
        <motion.span {...part(0)}>
          <Icon className={ICON} aria-hidden />
        </motion.span>
      )}
      <Heading className="t-heading" {...part(firstTextOrder)}>
        {title}
      </Heading>
      {hint && (
        <motion.p className={HINT} {...part(firstTextOrder + 1)}>
          {hint}
        </motion.p>
      )}
      {action && (
        <motion.div className="pt-2" {...part(firstTextOrder + (hint ? 2 : 1))}>
          {action}
        </motion.div>
      )}
    </div>
  )
}
