import { ChevronsUpDown } from 'lucide-react'
import { useId, useMemo } from 'react'
import { INSTRUMENTS } from '../../api/vocabulary'
import { Group } from '../../ui/form/Group'
import { Switch } from '../../ui/form/Switch'
import { Menu, type MenuEntry } from '../../ui/Menu'
import { PressableRow } from '../../ui/PressableRow'
import {
  allUseTunings,
  CHOOSE_TITLE_COLUMN,
  COLUMN_GOES_TO,
  columnButtonName,
  COLUMNS_HELP_URL,
  COLUMNS_NOTE,
  columnsFoundText,
  FIRST_ROW_IS_COLUMN_NAMES,
  HELP_WITH_COLUMNS,
  MORE_TUNINGS,
  OTHER_COLUMNS,
  SUGGESTED,
  TUNING_HAS_NO_INSTRUMENT,
  turnsOnText,
  unnamedColumn,
  YOUR_COLUMNS,
} from './importCopy'
import { ImportHelp } from './ImportHelp'
import type { ColumnChoices, FoundTable } from './importPages'
import { LeftToChoose } from './LeftToChoose'
import type { ColumnChoice } from './table/columns'
import { countTuneRows, summarizeTable, type ColumnSummary } from './table/summary'
import { instrumentOfTarget, targetLabel, tuningTarget, type ColumnTarget } from './table/targets'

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
  const count = columns.length
  const summary = useMemo(
    () => summarizeTable(table.rows, headerRow, count),
    [table, headerRow, count],
  )
  const tuneCount = useMemo(() => countTuneRows(summary.rows, columns), [summary, columns])
  const hasTitle = columns.some(({ target }) => target === 'title')
  const waiting = columns.filter(({ target }) => target === 'choose_instrument').length
  const turnedOn = INSTRUMENTS.filter(
    (instrument) =>
      !played.has(instrument) && columns.some(({ target }) => target === tuningTarget(instrument)),
  )
  return (
    <>
      <p className="t-body px-4 font-semibold">
        {columnsFoundText(tuneCount + table.otherTunes.length, count)}
      </p>
      <p className="t-body text-secondary px-4 pt-1">{COLUMNS_NOTE}</p>
      <div className="px-4 pt-1">
        <LeftToChoose count={waiting + (hasTitle ? 0 : 1)} />
      </div>
      <Group
        header={YOUR_COLUMNS}
        error={hasTitle ? undefined : CHOOSE_TITLE_COLUMN}
        footer={turnedOn.length > 0 ? turnsOnText(turnedOn) : undefined}
      >
        {columns.map((choice, column) => (
          <ColumnRow
            key={column}
            name={summary.columns[column]?.name || unnamedColumn(column + 1)}
            summary={summary.columns[column]}
            choice={choice}
            onChange={(target) => onChange(column, target)}
          />
        ))}
      </Group>
      <Group>
        <Switch
          label={FIRST_ROW_IS_COLUMN_NAMES}
          isSelected={headerRow !== null}
          onChange={onHasColumnNames}
        />
      </Group>
      <ImportHelp label={HELP_WITH_COLUMNS} href={COLUMNS_HELP_URL} />
    </>
  )
}

function ColumnRow({
  name,
  summary,
  choice,
  onChange,
}: {
  name: string
  summary: ColumnSummary | undefined
  choice: ColumnChoice
  onChange: (target: ColumnTarget) => void
}) {
  const { target, fittingInstruments } = choice
  const isWaiting = target === 'choose_instrument'
  const id = useId()
  return (
    <Menu
      label={COLUMN_GOES_TO}
      choiceMode="single"
      trigger={
        <PressableRow
          aria-label={columnButtonName(name, targetLabel(target))}
          aria-describedby={isWaiting ? `${id}-samples ${id}-reason` : `${id}-samples`}
          className="flex-wrap gap-y-1 py-2.5"
        >
          <span className="min-w-0 flex-1 basis-40">
            <span className="block wrap-anywhere">{name}</span>
            <span id={`${id}-samples`} className="t-secondary text-secondary block wrap-anywhere">
              {summary?.samples.join(', ')}
            </span>
            {isWaiting && (
              <span id={`${id}-reason`} className="t-secondary block pt-1">
                {fittingInstruments.length > 1
                  ? allUseTunings(fittingInstruments)
                  : TUNING_HAS_NO_INSTRUMENT}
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
      items={() => targetItems(choice, summary?.hasNamedTunings ?? false, onChange)}
    />
  )
}

/** The targets of a column. One whose tuning can be for several instruments starts with those. */
function targetItems(
  { target: chosen, fittingInstruments }: ColumnChoice,
  hasNamedTunings: boolean,
  onChange: (target: ColumnTarget) => void,
): MenuEntry[] {
  const offered = TARGETS.filter(
    (target) => target !== 'tunings' || hasNamedTunings || chosen === 'tunings',
  )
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
