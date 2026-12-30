import { Group } from '../../ui/form/Group'
import { Switch } from '../../ui/form/Switch'
import { FIRST_ROW_IS_COLUMN_NAMES } from './importCopy'

/** Says whether the first row of a table holds the names of its columns. */
export function ColumnNamesSwitch({
  isSelected,
  onChange,
}: {
  isSelected: boolean
  onChange: (hasColumnNames: boolean) => void
}) {
  return (
    <Group>
      <Switch label={FIRST_ROW_IS_COLUMN_NAMES} isSelected={isSelected} onChange={onChange} />
    </Group>
  )
}
