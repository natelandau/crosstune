import { ChevronsUpDown } from 'lucide-react'
import { PressableRow } from '../../../ui/PressableRow'
import { TAP_AREA } from '../../../ui/tapArea'
import { ColumnMenu } from '../ColumnMenu'
import { targetLabel, type ColumnTarget } from '../table/targets'
import type { ShownColumn } from '../useShownColumns'
import { MORE_COLUMN } from './FoundTuneRow'
import type { TuneColumn } from './tuneColumns'

/** The names of a table's columns over its tunes, each with the choice of what it holds. */
export function SheetColumnsHeader({
  shown,
  columns,
  reasonId,
  onChange,
}: {
  shown: readonly ShownColumn[]
  /** The same columns, as the rows below lay them out. */
  columns: readonly TuneColumn[]
  /** The id of the text that says why a column waits. */
  reasonId: (column: number) => string
  onChange: (column: number, target: ColumnTarget) => void
}) {
  return (
    <div className="flex items-end gap-1 ps-1 pe-1 pt-3 pb-2">
      <span className="w-(--target) shrink-0" />
      {shown.map((column, index) => (
        <ColumnPicker
          key={index}
          column={column}
          // The text of a title in the first column starts at the edge of its field.
          box={`${columns[index]?.width ?? ''} ${index === 0 && column.choice.target === 'title' ? 'pe-2' : 'px-2'}`}
          reasonId={column.reason ? reasonId(index) : undefined}
          onChange={(target) => onChange(index, target)}
        />
      ))}
      <span className={MORE_COLUMN} />
    </div>
  )
}

function ColumnPicker({
  column,
  box,
  reasonId,
  onChange,
}: {
  column: ShownColumn
  /** The classes for its width and its inset. */
  box: string
  reasonId: string | undefined
  onChange: (target: ColumnTarget) => void
}) {
  const { target } = column.choice
  const tone = target === 'dont_import' ? 'bg-field text-secondary' : 'bg-tint text-on-tint'
  return (
    <div className={`${box} flex flex-col items-start gap-1`}>
      <span aria-hidden className="t-secondary line-clamp-2 wrap-anywhere">
        {column.name}
      </span>
      <ColumnMenu
        column={column}
        onChange={onChange}
        trigger={
          <PressableRow
            variant="plain"
            aria-label={column.buttonName}
            aria-describedby={reasonId}
            className={`t-secondary inline-flex min-h-(--size-regular) max-w-full items-center gap-1 rounded-full! py-1 ps-3 pe-2 text-start font-semibold ${tone} ${TAP_AREA}`}
          >
            <span className="min-w-0 wrap-break-word">{targetLabel(target)}</span>
            <ChevronsUpDown className="size-4 shrink-0" aria-hidden />
          </PressableRow>
        }
      />
    </div>
  )
}
