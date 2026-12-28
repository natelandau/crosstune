import type { ComponentProps } from 'react'
import { INSTRUMENTS } from '../../api/vocabulary'
import { Menu, type MenuEntry } from '../../ui/Menu'
import { COLUMN_GOES_TO, MORE_TUNINGS, OTHER_COLUMNS, SUGGESTED } from './importCopy'
import { instrumentOfTarget, targetLabel, tuningTarget, type ColumnTarget } from './table/targets'
import type { ShownColumn } from './useShownColumns'

const TUNING_TARGETS = INSTRUMENTS.map(tuningTarget)
const TARGETS: readonly ColumnTarget[] = [
  'title',
  'alternate_titles',
  'status',
  'key',
  'modes',
  ...TUNING_TARGETS,
  'tunings',
  'genre',
  'tune_type',
  'time_signature',
  'part_structure',
  'composer_names',
  'learned_from_names',
  'learned_on',
  'notes',
  'links',
  'dont_import',
]

/** The choice of what one column of a table is imported as, opened by `trigger`. */
export function ColumnMenu({
  column,
  trigger,
  onChange,
}: {
  column: ShownColumn
  trigger: ComponentProps<typeof Menu>['trigger']
  onChange: (target: ColumnTarget) => void
}) {
  return (
    <Menu
      label={COLUMN_GOES_TO}
      choiceMode="single"
      trigger={trigger}
      items={() => targetItems(column, onChange)}
    />
  )
}

/** The targets of a column. One whose tuning can be for several instruments starts with those. */
function targetItems(
  { choice: { target: chosen, fittingInstruments }, offersNamedTunings }: ShownColumn,
  onChange: (target: ColumnTarget) => void,
): MenuEntry[] {
  const offered = TARGETS.filter((target) => target !== 'tunings' || offersNamedTunings)
  const itemsOf = (targets: readonly ColumnTarget[], header?: string): MenuEntry[] =>
    targets.map((target, index) => ({
      id: target,
      label: targetLabel(target),
      checked: target === chosen,
      header: index === 0 ? header : undefined,
      onAction: () => onChange(target),
    }))
  if (fittingInstruments.length === 0 && chosen !== 'choose_instrument') return itemsOf(offered)
  const suggested: ColumnTarget[] = [...fittingInstruments.map(tuningTarget), 'dont_import']
  const others = offered.filter((target) => !suggested.includes(target))
  return [
    ...itemsOf(suggested, SUGGESTED),
    ...itemsOf(
      others.filter((target) => instrumentOfTarget(target)),
      MORE_TUNINGS,
    ),
    ...itemsOf(
      others.filter((target) => !instrumentOfTarget(target)),
      OTHER_COLUMNS,
    ),
  ]
}
