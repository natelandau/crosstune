import { ChevronsUpDown } from 'lucide-react'
import { useRef, useState } from 'react'
import { Button as AriaButton } from 'react-aria-components'
import { NOT_SET } from '../fieldCopy'
import { PopoverDialog } from '../PopoverDialog'
import { deviceToday, type CalendarDay } from './calendarDay'
import { DateCalendar, preloadDateControls } from './LazyDateControls'
import { FIELD_LABEL, FIELD_ROW_PRESSABLE, FIELD_VALUE_SHAPE } from './FieldRow'

/**
 * A date as a form row: the label leads and the date trails, and a press opens a calendar at
 * the row. A pick, Today, or Clear Date sets the date and closes it. A whole date typed into
 * the calendar is kept when it closes, except by Escape.
 */
export function DateRow({
  label,
  value,
  text,
  emptyText = NOT_SET,
  canClear = value !== null,
  onChange,
}: {
  label: string
  value: CalendarDay | null
  /** The date as the row reads it, or null for `emptyText`. */
  text: string | null
  emptyText?: string
  /**
   * Offers Clear Date, as for a date that differs across several items. Defaults to having a
   * date.
   */
  canClear?: boolean
  onChange: (day: CalendarDay | null) => void
}) {
  const trigger = useRef<HTMLButtonElement>(null)
  const [isOpen, setOpen] = useState(false)
  const [latest, setLatest] = useState(deviceToday)
  const draft = useRef<CalendarDay | null>(null)
  const escaped = useRef(false)
  const close = (day: CalendarDay | null | undefined) => {
    if (day !== undefined) onChange(day)
    setOpen(false)
  }
  return (
    <>
      <AriaButton
        ref={trigger}
        aria-haspopup="dialog"
        aria-expanded={isOpen}
        onPressStart={preloadDateControls}
        onPress={() => {
          draft.current = null
          escaped.current = false
          setLatest(deviceToday())
          setOpen(true)
        }}
        className={FIELD_ROW_PRESSABLE}
      >
        <span className={FIELD_LABEL}>{label}</span>
        <span
          className={`${FIELD_VALUE_SHAPE} ${text === null ? 'text-secondary' : 'text-primary'}`}
        >
          {text ?? emptyText}
        </span>
        <ChevronsUpDown className="text-secondary size-4 shrink-0" aria-hidden />
      </AriaButton>
      <PopoverDialog
        label={label}
        triggerRef={trigger}
        isOpen={isOpen}
        placement="bottom end"
        onOpenChange={(open) => {
          if (open) setOpen(true)
          else close(escaped.current ? undefined : (draft.current ?? undefined))
        }}
      >
        <div
          // Heard on the way up, so an Escape a control inside takes for itself never counts;
          // the popover hears it next and closes.
          onKeyDown={(event) => {
            if (event.key === 'Escape' && !event.defaultPrevented) escaped.current = true
          }}
        >
          <DateCalendar
            label={label}
            value={value}
            latest={latest}
            autoFocus
            onPick={close}
            canClear={canClear}
            onClear={() => close(null)}
            onDraft={(day) => void (draft.current = day)}
          />
        </div>
      </PopoverDialog>
    </>
  )
}
