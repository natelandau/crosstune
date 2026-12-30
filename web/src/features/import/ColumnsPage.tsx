import { ChevronsUpDown } from 'lucide-react'
import { useId, useMemo } from 'react'
import { INSTRUMENTS } from '../../api/vocabulary'
import { Group } from '../../ui/form/Group'
import { PressableRow } from '../../ui/PressableRow'
import { leftInColumns } from './columnChoices'
import { ColumnMenu } from './ColumnMenu'
import { ColumnNamesSwitch } from './ColumnNamesSwitch'
import {
  CHOOSE_TITLE_COLUMN,
  COLUMNS_HELP_URL,
  COLUMNS_NOTE,
  columnsFoundText,
  HELP_WITH_COLUMNS,
  turnsOnText,
  YOUR_COLUMNS,
} from './importCopy'
import { ImportHelp } from './ImportHelp'
import type { ColumnChoices, FoundTable } from './importPages'
import { LeftToChoose } from './LeftToChoose'
import { countTuneRows } from './table/summary'
import { targetLabel, tuningTarget, type ColumnTarget } from './table/targets'
import { useShownColumns, type ShownColumn } from './useShownColumns'

/** Shows what each column of a table is imported as, and lets the person change it. */
export function ColumnsPage({
  table,
  choices,
  onChange,
  onHasColumnNames,
}: {
  table: FoundTable
  choices: ColumnChoices
  onChange: (column: number, target: ColumnTarget) => void
  onHasColumnNames: (hasColumnNames: boolean) => void
}) {
  const { columns, headerRow, played } = choices
  const { columns: shown, rows } = useShownColumns(table, choices)
  const tuneCount = useMemo(() => countTuneRows(table.rows, rows, columns), [table, rows, columns])
  const hasTitle = columns.some(({ target }) => target === 'title')
  const turnedOn = INSTRUMENTS.filter(
    (instrument) =>
      !played.has(instrument) && columns.some(({ target }) => target === tuningTarget(instrument)),
  )
  return (
    <>
      <p className="t-body px-4 font-semibold">
        {columnsFoundText(tuneCount + table.otherTunes.length, columns.length)}
      </p>
      <p className="t-body text-secondary px-4 pt-1">{COLUMNS_NOTE}</p>
      <div className="px-4 pt-1">
        <LeftToChoose count={leftInColumns(choices)} />
      </div>
      <Group
        header={YOUR_COLUMNS}
        error={hasTitle ? undefined : CHOOSE_TITLE_COLUMN}
        footer={turnedOn.length > 0 ? turnsOnText(turnedOn) : undefined}
      >
        {shown.map((column, index) => (
          <ColumnRow key={index} column={column} onChange={(target) => onChange(index, target)} />
        ))}
      </Group>
      <ColumnNamesSwitch isSelected={headerRow !== null} onChange={onHasColumnNames} />
      <ImportHelp label={HELP_WITH_COLUMNS} href={COLUMNS_HELP_URL} />
    </>
  )
}

function ColumnRow({
  column,
  onChange,
}: {
  column: ShownColumn
  onChange: (target: ColumnTarget) => void
}) {
  const { name, buttonName, samples, reason } = column
  const { target } = column.choice
  const id = useId()
  return (
    <ColumnMenu
      column={column}
      onChange={onChange}
      trigger={
        <PressableRow
          aria-label={buttonName}
          aria-describedby={reason ? `${id}-samples ${id}-reason` : `${id}-samples`}
          className="flex-wrap gap-y-1 py-2.5"
        >
          <span className="min-w-0 flex-1 basis-40">
            <span className="block wrap-anywhere">{name}</span>
            <span id={`${id}-samples`} className="t-secondary text-secondary block wrap-anywhere">
              {samples.join(', ')}
            </span>
            {reason && (
              <span id={`${id}-reason`} className="t-secondary block pt-1">
                {reason}
              </span>
            )}
          </span>
          <span className="ms-auto flex max-w-full items-center gap-1">
            <span className={target === 'dont_import' ? 'text-secondary' : 'font-semibold'}>
              {targetLabel(target)}
            </span>
            <ChevronsUpDown className="text-secondary size-4 shrink-0" aria-hidden />
          </span>
        </PressableRow>
      }
    />
  )
}
