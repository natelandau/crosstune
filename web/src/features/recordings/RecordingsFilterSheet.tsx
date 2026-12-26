import type { Instrument } from '../../api/vocabulary'
import { sameText } from '../../text/fold'
import { DONE } from '../../ui/confirmCopy'
import { NOT_SET } from '../../ui/fieldCopy'
import { ANY, FILTERS, RESET } from '../../ui/filterCopy'
import { Group } from '../../ui/form/Group'
import { Picker } from '../../ui/form/Picker'
import { spokenKey } from '../../ui/keyName'
import { Sheet } from '../../ui/Sheet'
import {
  ANY_PICK,
  DEFAULT_RECORDINGS_FILTERS,
  recordingsFilterLabel,
  setRecordingsFilterCount,
  type RecordingFilterChoices,
  type RecordingsFilterField,
  type RecordingsFilterPick,
  type RecordingsFilters,
} from './recordingsFilters'

// No value can be the Not Set choice's id: a stored value never holds a NUL.
const NOT_SET_ID = '\u0000not_set'

/**
 * A filter's options and the id its pick selects. A picked value no recording holds any more
 * keeps an option of its own, so the pick never reads as Any while the list stays narrowed.
 */
function pickerChoice(
  values: readonly string[],
  pick: RecordingsFilterPick,
): { options: string[]; selected: string | null } {
  if (pick.kind === 'any') return { options: [...values], selected: null }
  if (pick.kind === 'not_set') return { options: [...values], selected: NOT_SET_ID }
  const match = values.find((value) => sameText(value, pick.value))
  if (match !== undefined) return { options: [...values], selected: match }
  return { options: [...values, pick.value], selected: pick.value }
}

const pickOf = (id: string | null): RecordingsFilterPick =>
  id === null ? ANY_PICK : id === NOT_SET_ID ? { kind: 'not_set' } : { kind: 'is', value: id }

/**
 * The Recordings filters, `fields` in order, each Any, the values the recordings hold, then
 * Not Set. A choice applies at once, and Reset returns every filter to Any.
 */
export function RecordingsFilterSheet({
  isOpen,
  onOpenChange,
  fields,
  played,
  filters,
  choices,
  onChange,
  onClosed,
}: {
  isOpen: boolean
  onOpenChange: (open: boolean) => void
  fields: readonly RecordingsFilterField[]
  /** The instruments the musician plays, which decide what a banjo is called. */
  played: ReadonlySet<Instrument>
  filters: RecordingsFilters
  choices: RecordingFilterChoices
  onChange: (patch: Partial<RecordingsFilters>) => void
  onClosed?: () => void
}) {
  return (
    <Sheet
      isOpen={isOpen}
      onOpenChange={onOpenChange}
      onClosed={onClosed}
      title={FILTERS}
      cancel={null}
      tertiary={{
        label: RESET,
        onPress: () => onChange(DEFAULT_RECORDINGS_FILTERS),
        isDisabled: setRecordingsFilterCount(filters) === 0,
      }}
      primary={{ label: DONE, onPress: () => onOpenChange(false) }}
    >
      <Group>
        {fields.map((field) => {
          const { options, selected } = pickerChoice(choices[field], filters[field])
          return (
            <Picker
              key={field}
              label={recordingsFilterLabel(field, played)}
              value={selected}
              options={[
                // A key reads aloud in words, as every other key control does: "B flat".
                ...options.map((value) => ({
                  id: value,
                  label: value,
                  accessibleName: field === 'key' ? spokenKey(value) : undefined,
                  isMasked: field === 'location',
                })),
                { id: NOT_SET_ID, label: NOT_SET },
              ]}
              emptyLabel={ANY}
              onChange={(id) => onChange({ [field]: pickOf(id) })}
            />
          )
        })}
      </Group>
    </Sheet>
  )
}
