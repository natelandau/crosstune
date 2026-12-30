import { Check, ChevronsUpDown } from 'lucide-react'
import {
  Button as AriaButton,
  Label,
  ListBox,
  ListBoxItem,
  Popover,
  Select,
  Text,
  SelectValue,
  type Key,
} from 'react-aria-components'
import { useRef } from 'react'
import { useStampedDensity } from '../../platform/density'
import { Menu } from '../Menu'
import { OverlayClaim } from '../overlayClaim'
import {
  FIELD_LABEL,
  FIELD_ROW_BARE,
  FIELD_VALUE_SHAPE,
  FIELD_ROW_PRESSABLE,
  ROW_HOVER,
} from './FieldRow'
import { LISTBOX_SURFACE, OPTION_ROW } from '../popoverClasses'

export interface PickerOption {
  id: string
  label: string
  /** A line under the label in the list, such as a count. */
  description?: string
  /** The name a screen reader reads in place of the label, such as "B flat" for "Bb". */
  accessibleName?: string
  /** Masks the label from session capture, such as a place name. */
  isMasked?: boolean
}

// No option id can be the empty choice's: ids are stored values, which never hold a NUL.
const EMPTY = '\u0000empty'

const INVALID = 'ring-danger rounded-(--radius) ring-2 ring-inset'

/**
 * At the largest text size the label and the value wrap, since even a short value may not fit
 * beside its label. The label narrows first, down to its longest word, so a word of the value
 * splits only when it is too long for the rest of the row.
 */
const LABEL_WHEN_LARGE = 'in-data-[text-size=large]:py-1.5 in-data-[text-size=large]:shrink-9999'
/** The box beside the label starts at the width of its value, which is what the label gives way to. */
const BESIDE_LABEL_WHEN_LARGE = 'in-data-[text-size=large]:basis-auto'
/** With a pointer the value holds a copy of its option's text, which has its own one-line rule. */
const VALUE_WHEN_LARGE = `${BESIDE_LABEL_WHEN_LARGE} in-data-[text-size=large]:py-1.5 in-data-[text-size=large]:wrap-break-word in-data-[text-size=large]:whitespace-normal in-data-[text-size=large]:**:whitespace-normal`

/**
 * A closed choice as a field row: the label leads and the current value trails, eliding
 * first. It opens an action sheet on touch and a popover list box on pointer, with the empty
 * choice, named for what it does, first when there is one.
 */
export function Picker({
  label,
  value,
  options,
  emptyLabel,
  isDisabled = false,
  isInvalid = false,
  describedBy,
  autoFocus = false,
  onChange,
  onChoose,
}: {
  label: string
  /** The chosen option's id, or null for the empty choice. */
  value: string | null
  options: readonly PickerOption[]
  /** Names the empty choice; without it the choice is required and offers no empty one. */
  emptyLabel?: string
  /** Holds the row still, its value showing, until the field it narrows has one. */
  isDisabled?: boolean
  /** Marks the row as the reason its form is refused. */
  isInvalid?: boolean
  /** The id of the message that says why the row is refused. */
  describedBy?: string
  /** Focuses the row as it mounts, as the first field of an editor that just opened. */
  autoFocus?: boolean
  onChange: (id: string | null) => void
  /** Called on every pick, never on a dismissal. A pick of the value already chosen sends no
   * change, so this is the one sign that the musician chose it. */
  onChoose?: () => void
}) {
  const touch = useStampedDensity() === 'touch'
  // Held from a press on an option to its end, and read as the list closes, since a pick and
  // a dismissal close it alike and a pick of the current value sends no change. React Aria
  // picks from the keyboard, and so closes, before the item's own press start runs, so the
  // close reads it a microtask later. A press that ends off its option clears it a task later,
  // since a screen reader's click ends its press before it picks.
  const picking = useRef(false)
  // A button may not carry aria-invalid, so a refused row is described by its reason and
  // drawn in the danger color; data-invalid also lets a form find it to focus.
  const invalid = isInvalid ? INVALID : ''
  // A value no option holds, such as a stale filter, keeps an option of its own so it never
  // reads as the empty choice.
  const stale = value !== null && !options.some((option) => option.id === value)
  const all: PickerOption[] = [
    ...(emptyLabel === undefined ? [] : [{ id: EMPTY, label: emptyLabel }]),
    ...options,
    ...(stale ? [{ id: value, label: value }] : []),
  ]
  const selected = value ?? EMPTY
  const choose = (id: Key | null) => onChange(id === null || id === EMPTY ? null : String(id))
  const chosen = all.find((option) => option.id === selected)
  const shown = chosen?.label ?? emptyLabel ?? ''
  const mask = (option?: PickerOption) => (option?.isMasked ? 'ph-no-capture' : '')
  // A chosen value reads as a value; the empty choice reads like Not set in a text field.
  const valueClass = `${FIELD_VALUE_SHAPE} ${VALUE_WHEN_LARGE} ${selected === EMPTY ? 'text-secondary' : 'text-primary'} ${mask(chosen)}`

  if (touch) {
    return (
      <Menu
        label={label}
        choiceMode="single"
        trigger={
          <AriaButton
            isDisabled={isDisabled}
            autoFocus={autoFocus}
            aria-describedby={isInvalid ? describedBy : undefined}
            data-invalid={isInvalid || undefined}
            className={`${FIELD_ROW_PRESSABLE} disabled:opacity-40 ${invalid}`}
          >
            <span className={`${FIELD_LABEL} ${LABEL_WHEN_LARGE}`}>{label}</span>
            <span className={valueClass}>{shown}</span>
            <ChevronsUpDown className="text-secondary size-4 shrink-0" aria-hidden />
          </AriaButton>
        }
        items={all.map((option) => ({
          id: option.id,
          label: option.label,
          description: option.description,
          accessibleName: option.accessibleName,
          isMasked: option.isMasked,
          checked: option.id === selected,
          onAction: () => {
            choose(option.id)
            onChoose?.()
          },
        }))}
      />
    )
  }

  return (
    <Select
      value={selected}
      onChange={(id) => choose(id as Key | null)}
      isDisabled={isDisabled}
      isInvalid={isInvalid}
      autoFocus={autoFocus}
      onOpenChange={(open) => {
        if (open) picking.current = false
        else
          queueMicrotask(() => {
            if (picking.current) onChoose?.()
            picking.current = false
          })
      }}
      // The whole root: React Aria adds a hidden native select holding every option's label.
      className={`${FIELD_ROW_BARE} ${ROW_HOVER} relative data-[disabled]:opacity-40 data-[disabled]:hover:bg-transparent ${invalid} ${all.some((option) => option.isMasked) ? 'ph-no-capture' : ''}`}
    >
      <Label className={`${FIELD_LABEL} ${LABEL_WHEN_LARGE} ps-4`}>{label}</Label>
      {/* The button's hit area covers the whole row, so a press on the label opens it too. */}
      <AriaButton
        aria-describedby={isInvalid ? describedBy : undefined}
        data-invalid={isInvalid || undefined}
        className={`flex min-h-(--size-row) min-w-0 flex-1 items-center justify-end gap-1 pe-4 after:absolute after:inset-0 after:content-[''] ${BESIDE_LABEL_WHEN_LARGE}`}
      >
        <SelectValue className={valueClass} />
        <ChevronsUpDown className="text-secondary size-4 shrink-0" aria-hidden />
      </AriaButton>
      <Popover placement="bottom end" className={LISTBOX_SURFACE}>
        <OverlayClaim />
        {/* Escape always dismisses, even with a press still held on an option. */}
        <div
          onKeyDownCapture={(event) => {
            if (event.key === 'Escape') picking.current = false
          }}
        >
          <ListBox items={all} className="outline-none">
            {(option) => (
              <ListBoxItem
                id={option.id}
                textValue={option.label}
                aria-label={option.accessibleName}
                onPressStart={() => void (picking.current = true)}
                onPressEnd={() => void setTimeout(() => void (picking.current = false))}
                className={`${OPTION_ROW} ${mask(option)}`}
              >
                {({ isSelected }) => (
                  <>
                    {/* The label slot would name the option over its accessible name. */}
                    {option.accessibleName ? (
                      <span className="min-w-0 flex-1 truncate">{option.label}</span>
                    ) : (
                      <Text slot="label" className="min-w-0 flex-1 truncate">
                        {option.label}
                      </Text>
                    )}
                    {option.description && (
                      <Text
                        slot="description"
                        className="t-secondary text-secondary t-num shrink-0"
                      >
                        {option.description}
                      </Text>
                    )}
                    {isSelected && <Check className="text-primary size-5 shrink-0" aria-hidden />}
                  </>
                )}
              </ListBoxItem>
            )}
          </ListBox>
        </div>
      </Popover>
    </Select>
  )
}
