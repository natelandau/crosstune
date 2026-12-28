import { Check, ChevronsUpDown } from 'lucide-react'
import { useEffect, useRef, useState } from 'react'
import {
  Button as AriaButton,
  ComboBox,
  Input,
  Label,
  ListBox,
  ListBoxItem,
  Popover,
  type Key,
} from 'react-aria-components'
import { containsText } from '../../text/fold'
import { OverlayClaim } from '../overlayClaim'
import { FIELD_LABEL, FIELD_ROW_BARE, ROW_HOVER } from './FieldRow'
import { LISTBOX_SURFACE, OPTION_ROW } from '../popoverClasses'

// No suggestion can be this, so the choice never collides with a real value.
const KEEP = '\u0000keep'

/** A leading choice that leaves the field as it is, for a row over values that disagree. */
export interface SuggestKeep {
  label: string
  /** True while the field is left as it is, so the empty field shows `label` as a placeholder. */
  kept: boolean
  onKeep: () => void
}

/**
 * An open vocabulary as a field row: the musician types the value straight in, and the
 * suggestions below narrow as they type. Picking a suggestion sets it, and a value no suggestion
 * holds is as good as one that does. An empty field is empty, and deleting the text empties it.
 */
export function SuggestField({
  label,
  rowLabel = label,
  value,
  suggestions,
  maxLength,
  keep,
  autoFocus = false,
  onChange,
  onPick,
}: {
  /** The accessible name, and the visible label unless `rowLabel` shortens it. */
  label: string
  /** The visible label, for a row under a header that already carries part of the name. */
  rowLabel?: string
  value: string
  suggestions: readonly string[]
  maxLength?: number
  keep?: SuggestKeep
  autoFocus?: boolean
  onChange: (value: string) => void
  /** Called after `onChange` when the value came from picking a suggestion rather than typing. */
  onPick?: (value: string) => void
}) {
  // Whether the press now down began on the field row: its label, input, or chevron. The list
  // opens as the press starts, so a quick click can lift over an option, and React Aria picks
  // an option on any mouse release over it, wherever the press began.
  const pressOnField = useRef(false)
  // A press elsewhere blurs the field, and a surface that holds focus returns it while the
  // press is still down. A list opened on that focus sits above the surface, which then ignores
  // the release that would have closed it, so only the musician's own focus opens the list.
  const [pressElsewhere, setPressElsewhere] = useState(false)
  const row = useRef<HTMLDivElement>(null)
  const list = useRef<HTMLElement>(null)
  useEffect(() => {
    const down = (event: PointerEvent) => {
      const target = event.target as Node
      setPressElsewhere(!row.current?.contains(target) && !list.current?.contains(target))
    }
    const up = () => setPressElsewhere(false)
    window.addEventListener('pointerdown', down, true)
    window.addEventListener('pointerup', up, true)
    window.addEventListener('pointercancel', up, true)
    return () => {
      window.removeEventListener('pointerdown', down, true)
      window.removeEventListener('pointerup', up, true)
      window.removeEventListener('pointercancel', up, true)
    }
  }, [])
  const kept = keep?.kept === true
  const items = [
    // Offered only once the row is touched: a kept row already reads as kept. Its text is
    // empty, which React Aria writes to the input on a pick, so the kept field shows empty.
    ...(keep && !kept ? [{ id: KEEP, label: keep.label, text: '' }] : []),
    ...suggestions.map((choice) => ({ id: choice, label: choice, text: choice })),
  ]

  const choose = (key: Key | null) => {
    // A null key is React Aria letting go of a pick as the text moves on, which the typed text
    // already carries.
    if (key === null) return
    if (key === KEEP) keep?.onKeep()
    else {
      onChange(String(key))
      onPick?.(String(key))
    }
  }

  return (
    <ComboBox
      ref={row}
      defaultItems={items}
      allowsCustomValue
      // Only the text is controlled: React Aria owns the pick, so it closes the list after one
      // and never as typed text happens to match a suggestion.
      inputValue={kept ? '' : value}
      onInputChange={(text) => {
        if (!(kept && text === '')) onChange(text)
      }}
      onChange={choose}
      menuTrigger={pressElsewhere ? 'input' : 'focus'}
      // Keep alone has empty text, so it stays offered whatever is typed.
      defaultFilter={(text, input) => text === '' || containsText(text, input)}
      className={`${FIELD_ROW_BARE} ${ROW_HOVER} relative`}
      // Capture, since the chevron's press handling stops the event from bubbling.
      onPointerDownCapture={(event) => {
        // The list is portaled, so a press on an option reaches this handler through React
        // but lies outside the row on the page.
        if (!event.currentTarget.contains(event.target as Node)) return
        pressOnField.current = true
        // Cleared once the release has been handled, so a later press on an option counts.
        const clear = () => {
          window.removeEventListener('pointerup', clear, true)
          window.removeEventListener('pointercancel', clear, true)
          setTimeout(() => (pressOnField.current = false))
        }
        window.addEventListener('pointerup', clear, true)
        window.addEventListener('pointercancel', clear, true)
      }}
    >
      <Label className={`${FIELD_LABEL} ps-4`}>
        {rowLabel === label ? (
          label
        ) : (
          <>
            <span aria-hidden>{rowLabel}</span>
            <span className="sr-only">{label}</span>
          </>
        )}
      </Label>
      <Input
        autoFocus={autoFocus}
        maxLength={maxLength}
        placeholder={kept ? keep.label : undefined}
        className="t-body text-primary placeholder:text-secondary min-h-(--size-row) min-w-0 flex-1 truncate bg-transparent text-end in-[html[data-density=touch]]:text-[max(16px,1rem)]"
      />
      {/* It reaches back over the row's gap, and past it when text is small, so its target is wide
          enough with no change in the row. The 2rem are the icon and the inset at its end. */}
      <AriaButton className="text-secondary -ms-(--reach) flex min-h-(--size-row) shrink-0 items-center ps-(--reach) pe-4 [--reach:max(0.75rem,var(--target)-2rem)]">
        <ChevronsUpDown className="size-4" aria-hidden />
      </AriaButton>
      <Popover ref={list} placement="bottom end" className={LISTBOX_SURFACE}>
        <OverlayClaim />
        <ListBox
          className="outline-none"
          onPointerUpCapture={(event) => {
            if (pressOnField.current) event.stopPropagation()
          }}
        >
          {(item: (typeof items)[number]) => (
            <ListBoxItem id={item.id} textValue={item.text} className={OPTION_ROW}>
              {({ isSelected }) => (
                <>
                  <span className="min-w-0 flex-1 truncate">{item.label}</span>
                  {isSelected && <Check className="text-primary size-5 shrink-0" aria-hidden />}
                </>
              )}
            </ListBoxItem>
          )}
        </ListBox>
      </Popover>
    </ComboBox>
  )
}
