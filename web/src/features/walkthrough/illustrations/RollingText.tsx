import { AnimatePresence, motion, useReducedMotionConfig, type Transition } from 'motion/react'
import { useState } from 'react'

/** Where a changed character enters from: below when counting up, above when counting down. */
const ROLL = {
  enter: (countsDown: boolean) => ({ opacity: 0, y: countsDown ? '-60%' : '60%' }),
  shown: { opacity: 1, y: 0 },
  leave: (countsDown: boolean) => ({ opacity: 0, y: countsDown ? '60%' : '-60%' }),
}

/** A character position the text gains or loses: it rolls as a character does while its width opens or closes. */
const POSITION = {
  enter: (countsDown: boolean) => ({ ...ROLL.enter(countsDown), width: 0 }),
  shown: { ...ROLL.shown, width: 'auto' },
  leave: (countsDown: boolean) => ({ ...ROLL.leave(countsDown), width: 0 }),
}

/**
 * Draw `text` so a character that changes rolls: the new one enters as the old one leaves, as a
 * counting number does. With `value`, a smaller value than the last counts down and rolls the
 * other way; without it, every change counts up. Characters line up from the end, so a number
 * that gains or loses a digit keeps its unit in place, and the digit it gains or loses rolls in
 * or out. Under reduced motion a change swaps at once.
 */
export function RollingText({
  text,
  value,
  transition,
  className,
  testId,
}: {
  text: string
  value?: number
  transition: Transition
  className: string
  testId?: string
}) {
  const reduceMotion = useReducedMotionConfig() ?? false
  const [last, setLast] = useState({ value, countsDown: false })
  if (value !== last.value) {
    setLast({
      value,
      countsDown: value !== undefined && last.value !== undefined && value < last.value,
    })
  }
  const characters = [...text]
  const change = reduceMotion ? { duration: 0 } : transition
  return (
    <span data-testid={testId} className={`inline-flex ${className}`}>
      <AnimatePresence initial={false} custom={last.countsDown}>
        {characters.map((character, index) => (
          <motion.span
            key={characters.length - index}
            className="inline-grid overflow-hidden whitespace-pre"
            custom={last.countsDown}
            variants={POSITION}
            initial="enter"
            animate="shown"
            exit="leave"
            transition={change}
          >
            <AnimatePresence initial={false} custom={last.countsDown}>
              <motion.span
                key={character}
                className="[grid-area:1/1]"
                custom={last.countsDown}
                variants={ROLL}
                initial="enter"
                animate="shown"
                exit="leave"
                transition={change}
              >
                {character}
              </motion.span>
            </AnimatePresence>
          </motion.span>
        ))}
      </AnimatePresence>
    </span>
  )
}
