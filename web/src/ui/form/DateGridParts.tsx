import { ChevronLeft, ChevronRight } from 'lucide-react'
import { Button as AriaButton, Heading, type ButtonProps } from 'react-aria-components'
import { Button, type ButtonVariant } from '../Button'
import { useSubheadingLevel } from '../headingLevel'
import { CLEAR_DATE } from '../partialDate'
import { TAP_AREA } from '../tapArea'

/** The arrow buttons that page a date grid by a month, a year, or twelve years. */
const PAGE_ARROW = `${TAP_AREA} text-accent hover:bg-tint-subtle flex size-8 items-center justify-center rounded-full data-[disabled]:opacity-40`
/**
 * The button under every date grid, such as Today and Clear Date. Clearing a date is an ordinary
 * edit, so it draws in the accent like the rest.
 */
const DATE_ACTION: ButtonVariant = 'text'

/** A page arrow: a slot of the calendar around it, or its own name and press. */
type PageArrowProps = Pick<ButtonProps, 'slot' | 'aria-label' | 'isDisabled' | 'onPress'>

/**
 * A date grid's heading, with the arrows that page it on the trailing side. Inside a calendar,
 * leave `heading` out so the calendar fills it, and give each arrow its slot.
 */
export function DateGridHeader({
  heading,
  numeric = false,
  previous,
  next,
}: {
  heading?: string
  /** Sets the heading's digits at equal widths, for a heading of numbers alone. */
  numeric?: boolean
  previous: PageArrowProps
  next: PageArrowProps
}) {
  const headingLevel = useSubheadingLevel()
  return (
    <header className="flex items-center justify-between gap-2">
      <Heading
        level={headingLevel}
        className={numeric ? 't-body t-num font-semibold' : 't-body font-semibold'}
      >
        {heading}
      </Heading>
      <div className="flex items-center gap-2">
        <AriaButton {...previous} className={PAGE_ARROW}>
          <ChevronLeft className="size-5" aria-hidden />
        </AriaButton>
        <AriaButton {...next} className={PAGE_ARROW}>
          <ChevronRight className="size-5" aria-hidden />
        </AriaButton>
      </div>
    </header>
  )
}

/** The row under a date grid: the button that picks now, and Clear Date when `onClear` is given. */
export function DateGridFooter({
  now,
  canClear,
  onClear,
}: {
  now: { label: string; onPress: () => void }
  canClear: boolean
  onClear?: () => void
}) {
  return (
    <div className="border-border flex items-center justify-between border-t pt-2">
      <Button variant={DATE_ACTION} label={now.label} onPress={now.onPress} />
      {onClear && (
        <Button variant={DATE_ACTION} label={CLEAR_DATE} isDisabled={!canClear} onPress={onClear} />
      )}
    </div>
  )
}
