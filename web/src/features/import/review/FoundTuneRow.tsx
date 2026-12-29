import { ChevronDown, ChevronsUpDown, ChevronUp } from 'lucide-react'
import { memo, useId, useState, type ReactNode } from 'react'
import { STATUSES, TUNE_LIMITS, type TuneStatus } from '../../../api/vocabulary'
import { ALL_KEYS, STATUS_LABELS } from '../../../constants'
import { NOT_SET } from '../../../ui/fieldCopy'
import { Checkbox } from '../../../ui/form/Checkbox'
import { TextField } from '../../../ui/form/TextField'
import { IconButton } from '../../../ui/IconButton'
import { spokenKey } from '../../../ui/keyName'
import { Menu, type MenuEntry } from '../../../ui/Menu'
import { PressableRow } from '../../../ui/PressableRow'
import { StatusGlyph } from '../../../ui/StatusGlyph'
import { TAP_AREA } from '../../../ui/tapArea'
import { choices } from '../../tune/menuChoices'
import type { FoundTune } from '../foundTune'
import { editTuneName, includeLabel, keyOfTune, moreDetailsName, statusOfTune } from '../importCopy'
import { OPENER, openerMark } from '../openerMark'
import type { TableRow } from '../table/cells'
import { isImported, targetLabel, type ColumnTarget } from '../table/targets'
import { cellText, columnText } from './columnText'
import { FoundTuneFields, KeyField, StatusField } from './EditFoundTunePage'
import { PhotoCrop } from './PhotoCrop'
import { useReviewContext } from './ReviewContext'
import type { ReviewRow } from './reviewModel'
import { nameOf } from './rowNames'
import { TUNE_COLUMNS, type TuneColumn } from './tuneColumns'

/** What a row does, with handlers that stay the same from render to render. */
export interface FoundTuneActions {
  setIncluded: (key: string, included: boolean) => void
  change: (key: string, changes: Partial<FoundTune>) => void
  edit: (key: string) => void
}

/** Marks a row's element with its key, to find its checkbox after it went to another group. */
export const ROW_KEY = 'data-row-key'

/** The line of the photo in a row, only for a tune that the person has to check against it. */
function RowPhotoCrop({ tune: { hardToRead, page, position } }: { tune: FoundTune }) {
  return hardToRead ? <PhotoCrop page={page} position={position} /> : null
}

/** One tune on a phone, which opens on a page of its own. */
export const FoundTuneRow = memo(function FoundTuneRow({
  row,
  name,
  details = '',
  notes,
  actions,
}: {
  row: ReviewRow
  /** What its controls call it. */
  name: string
  details?: string
  notes: string
  actions: FoundTuneActions
}) {
  const detailsId = useId()
  return (
    <div className="flex items-start ps-1" {...{ [ROW_KEY]: row.key }}>
      <Checkbox
        label={includeLabel(name)}
        isSelected={row.included}
        onChange={(included) => actions.setIncluded(row.key, included)}
      />
      <PressableRow
        variant="plain"
        chevron
        aria-label={editTuneName(name)}
        aria-describedby={detailsId}
        {...{ [OPENER]: openerMark({ name: 'edit', row: row.key }) }}
        className="flex min-h-(--target) min-w-0 flex-1 items-center gap-3 py-2 ps-1 pe-4 text-start"
        onPress={() => actions.edit(row.key)}
      >
        <span className="flex min-w-0 flex-1 flex-col">
          <RowPhotoCrop tune={row.tune} />
          <span className="t-body wrap-anywhere">{nameOf(row)}</span>
          <span id={detailsId} className="t-secondary text-secondary flex flex-col wrap-anywhere">
            {details && <span>{details}</span>}
            {notes && <span>{notes}</span>}
          </span>
        </span>
      </PressableRow>
    </div>
  )
})

/** The width of the button that opens a row's other fields, for every header and row. */
export const MORE_COLUMN = 'flex w-11 shrink-0 justify-center'

/** The column names over `FoundTuneTableRow`s, whose controls name themselves. */
export function FoundTuneTableHeader() {
  return (
    <div
      aria-hidden
      className="t-secondary text-secondary flex min-h-(--size-regular) items-center gap-1 ps-1 pe-1"
    >
      <span className="w-(--target) shrink-0" />
      {TUNE_COLUMNS.map(({ target, width }) => (
        <span key={target} className={target === 'title' ? width : `${width} px-2`}>
          {targetLabel(target)}
        </span>
      ))}
      <span className={MORE_COLUMN} />
    </div>
  )
}

/** A row of a table that gives no tune yet, to see its values while the columns are chosen. */
export const SheetRow = memo(function SheetRow({
  tableRow,
  columns,
  date1904,
}: {
  tableRow: TableRow
  columns: readonly TuneColumn[]
  /** True when the table counts the days of its dates from 1904. */
  date1904: boolean
}) {
  return (
    <div className="flex min-h-(--target) items-center gap-1 ps-1 pe-1">
      <span className="w-(--target) shrink-0" />
      {columns.map((column, index) => (
        <ValueText
          key={index}
          column={column}
          text={cellText(column.target, tableRow, index, date1904)}
        />
      ))}
      <span className={MORE_COLUMN} />
    </div>
  )
})

/** A value that a row only shows. */
function ValueText({ column, text }: { column: TuneColumn; text: string }) {
  const { name, target, width } = column
  const tone = isImported(target) ? '' : 'text-secondary'
  return (
    <span className={`px-2 py-1 ${width}`}>
      <span className={`t-body line-clamp-3 wrap-anywhere ${tone}`}>
        {text && name && <span className="sr-only">{`${name}: `}</span>}
        {text}
      </span>
    </span>
  )
}

/** One tune on a large screen, with its values edited in place. */
export const FoundTuneTableRow = memo(function FoundTuneTableRow({
  row,
  name,
  titleLabel,
  keyText,
  status,
  details,
  notes,
  actions,
  columns = TUNE_COLUMNS,
  tableRow,
  date1904 = false,
}: {
  row: ReviewRow
  /** What its controls call it. */
  name: string
  /** Names the title field, whose value already says the title. */
  titleLabel: string
  /** The key and mode, null when there is neither. */
  keyText: string | null
  status: TuneStatus
  /** What the other columns do not show. */
  details: string
  notes: string
  actions: FoundTuneActions
  columns?: readonly TuneColumn[]
  /** The row of the imported table that the tune came from, with a cell for each column. */
  tableRow?: TableRow
  /** True when that table counts the days of its dates from 1904. */
  date1904?: boolean
}) {
  const [isOpen, setOpen] = useState(false)
  const { tune, key } = row

  const drawValue = (column: TuneColumn, index: number) => {
    const { target, width } = column
    switch (target) {
      case 'title':
        return (
          <div key={index} className={width}>
            {/* The field has its own inset, so its text starts where its header does. */}
            <div className={index === 0 ? '-ms-4' : '-mx-2'}>
              <TextField
                standalone
                label={titleLabel}
                value={tune.title}
                maxLength={TUNE_LIMITS.title}
                onChange={(title) => actions.change(key, { title })}
              />
            </div>
          </div>
        )
      case 'key':
        return (
          <ValueMenu
            key={index}
            name={keyOfTune(name)}
            className={width}
            items={() =>
              choices(tune.key ?? '', ALL_KEYS, (value) =>
                actions.change(key, { key: value || null }),
              ).map((item) => ({ ...item, accessibleName: spokenKey(item.label) }))
            }
          >
            <span className={`truncate ${keyText ? '' : 'text-secondary'}`}>
              {keyText ?? NOT_SET}
            </span>
          </ValueMenu>
        )
      case 'status':
        return (
          <ValueMenu
            key={index}
            name={statusOfTune(name)}
            className={width}
            items={() =>
              choices(
                status,
                STATUSES,
                (value) => {
                  if (value) actions.change(key, { status: value })
                },
                { label: (value) => STATUS_LABELS[value], withNone: false },
              )
            }
          >
            <StatusGlyph status={status} labelled />
          </ValueMenu>
        )
      default:
        return (
          <ValueText
            key={index}
            column={column}
            text={columnText(target, tune, tableRow, index, date1904)}
          />
        )
    }
  }
  return (
    <div {...{ [ROW_KEY]: key }}>
      <div className="flex items-center gap-1 ps-1 pe-1">
        <Checkbox
          label={includeLabel(name)}
          isSelected={row.included}
          onChange={(included) => actions.setIncluded(key, included)}
        />
        {columns.map(drawValue)}
        <span className={MORE_COLUMN}>
          <IconButton
            icon={isOpen ? ChevronUp : ChevronDown}
            label={moreDetailsName(name)}
            aria-expanded={isOpen}
            onPress={() => setOpen(!isOpen)}
          />
        </span>
      </div>
      <div className="ps-[calc(var(--target)+0.5rem)] pe-4">
        <RowPhotoCrop tune={tune} />
        {(details || notes) && (
          <p className="t-secondary text-secondary flex flex-col pb-2 wrap-anywhere">
            {details && <span>{details}</span>}
            {notes && <span>{notes}</span>}
          </p>
        )}
      </div>
      {isOpen && (
        <div className="group-rows ms-(--target) mb-2 flex flex-col">
          <OpenFields row={row} columns={columns} />
        </div>
      )}
    </div>
  )
})

/** The fields of an open row, with those of its own columns that the table does not have. */
function OpenFields({ row, columns }: { row: ReviewRow; columns: readonly TuneColumn[] }) {
  const review = useReviewContext()
  const hasColumn = (wanted: ColumnTarget) => columns.some(({ target }) => target === wanted)
  return (
    <>
      {!hasColumn('status') && <StatusField row={row} review={review} />}
      {!hasColumn('key') && <KeyField row={row} review={review} />}
      <FoundTuneFields row={row} review={review} />
    </>
  )
}

/** A value of a table that a press changes, from a menu. */
function ValueMenu({
  name,
  className,
  items,
  children,
}: {
  name: string
  className: string
  /** Builds the choices, only while the menu shows. */
  items: () => MenuEntry[]
  children: ReactNode
}) {
  const valueId = useId()
  return (
    <Menu
      label={name}
      choiceMode="single"
      trigger={
        <PressableRow
          variant="plain"
          aria-label={name}
          aria-describedby={valueId}
          className={`t-body flex min-h-(--size-regular) items-center gap-1 px-2 text-start ${TAP_AREA} ${className}`}
        >
          <span id={valueId} className="flex min-w-0 flex-1 items-center">
            {children}
          </span>
          <ChevronsUpDown className="text-secondary size-4 shrink-0" aria-hidden />
        </PressableRow>
      }
      items={items}
    />
  )
}
