import { AnimatePresence, motion, useReducedMotionConfig } from 'motion/react'
import { Children, isValidElement, type ReactNode } from 'react'
import { DURATION, EASE, SPRING } from '../theme/motion'
import { useFocusableWhileExiting } from './useFocusableWhileExiting'

/**
 * Stacks keyed children so each one that arrives opens its space on the spring and fades in, and
 * each one that leaves fades and closes, while the rest move to make room. Children present on
 * the first render show at once. Under reduced motion a child only fades.
 */
export function GrowingList({
  children,
  itemClassName,
}: {
  children: ReactNode
  /** Classes on each child's wrapper, such as corners it passes on to the child. */
  itemClassName?: string
}) {
  return (
    <AnimatePresence initial={false}>
      {Children.toArray(children).map((child) => (
        <GrowingItem key={isValidElement(child) ? child.key : undefined} className={itemClassName}>
          {child}
        </GrowingItem>
      ))}
    </AnimatePresence>
  )
}

function GrowingItem({ className, children }: { className?: string; children: ReactNode }) {
  const reduceMotion = useReducedMotionConfig() ?? false
  const item = useFocusableWhileExiting<HTMLDivElement>()
  // Clipped only while it moves, so a focus ring outside the child still shows at rest.
  const closed = reduceMotion
    ? { opacity: 0 }
    : { opacity: 0, height: 0, overflow: 'hidden' as const }
  return (
    <motion.div
      ref={item}
      initial={closed}
      animate={{
        opacity: 1,
        height: 'auto',
        transitionEnd: { overflow: 'visible' },
        transition: reduceMotion
          ? { duration: DURATION.short, ease: EASE }
          : { height: SPRING, opacity: SPRING },
      }}
      exit={{ ...closed, transition: { duration: DURATION.short, ease: EASE } }}
      className={className}
    >
      {children}
    </motion.div>
  )
}
