import { useId, useLayoutEffect, useMemo, useRef, useState, type ReactNode } from 'react'
import { ButtonContext } from 'react-aria-components'
import { useStampedDensity } from '../../../platform/density'
import { useFrame } from '../../../platform/frame'
import { Button } from '../../../ui/Button'
import { Group } from '../../../ui/form/Group'
import { isFocusLost } from '../../../ui/paneFocus'
import { PopoverDialog } from '../../../ui/PopoverDialog'
import { useLatest } from '../../../ui/useLatest'
import type { ImportSource } from '../../../usage/events'
import { TITLE_FIELD } from '../../tune/tuneFormCopy'
import { TITLE_REQUIRED } from '../../tune/tuneFormValues'
import type { FoundTune } from '../foundTune'
import { ColumnNamesSwitch } from '../ColumnNamesSwitch'
import {
  CHECK_THE_COLUMNS,
  CHOOSE_TITLE_COLUMN,
  CLICK_TO_CHANGE,
  columnReason,
  COLUMNS_HELP_URL,
  HARD_TO_READ_NOTE,
  hardToReadHeader,
  HELP_WITH_COLUMNS,
  IMPORT_HELP_URL,
  NO_TUNES_FOUND,
  notImportedNote,
  OVER_LIMIT_NOTE,
  repeatedTuneName,
  SET_FOR_ALL,
  SET_FOR_ALL_BUTTON,
  SHORTENED_NOTE,
  TAP_TO_CHANGE,
  trackOfList,
  tracksFromText,
  tuneOfList,
  tunesFoundText,
  tunesHeader,
  WHAT_CAN_I_PASTE,
} from '../importCopy'
import { ImportHelp } from '../ImportHelp'
import type { ColumnChoices, ColumnsPageData, FoundTable } from '../importPages'
import { OPENER, openerMark } from '../openerMark'
import type { PlaylistService } from '../sources/playlistLink'
import type { PhotoPage } from '../sources/usePhotoPages'
import type { TableRow } from '../table/cells'
import type { ColumnTarget } from '../table/targets'
import { useShownColumns } from '../useShownColumns'
import { withoutColumnValues } from './columnText'
import {
  FoundTuneRow,
  FoundTuneTableHeader,
  FoundTuneTableRow,
  ROW_KEY,
  SheetRow,
  type FoundTuneActions,
} from './FoundTuneRow'
import { PagePhotos } from './PagePhoto'
import { ReviewContext } from './ReviewContext'
import { IMPORT_LIMIT, needsTitle, type ReviewRow } from './reviewModel'
import { accessibleNames, nameOf } from './rowNames'
import { SameNameQuestions } from './SameNameQuestions'
import { SetForAllPage } from './SetForAllPage'
import { SheetColumnsHeader } from './SheetColumnsHeader'
import { narrowestTable, tuneColumn, type TuneColumn } from './tuneColumns'
import { foundDetails, otherDetails, shortKeyText } from './tuneDetails'
import { TuningQuestion } from './TuningQuestion'
import { answeredTuning } from './tunings'
import type { ReviewSession } from './useReview'

// The sheet's dialog gives its buttons a new context each time it draws, which would draw every
// button of a long list again for each typed letter. None of them is the dialog's own.
const NO_BUTTON_PROPS = {}

/** Where a source's tunes are checked, before Add writes them. */
export function ReviewPage({
  review,
  source,
  playlistService,
  photos,
  columnsPage,
  tableRows,
  onChangeColumn,
  onHasColumnNames,
  onEdit,
  onSetForAll,
}: SheetActions & {
  review: ReviewSession
  source: ImportSource
  /** The service of the playlist that the tunes are the tracks of. */
  playlistService?: PlaylistService
  /** The photos that the tunes were read from. None for another source. */
  photos: readonly PhotoPage[]
  /** The columns that the tunes were read with, or null for tunes that no table gave. */
  columnsPage: ColumnsPageData | null
  /** The table's row of each tune. */
  tableRows: readonly TableRow[]
  /** Open the page of one row, on a phone. */
  onEdit: (row: string) => void
  onSetForAll: () => void
}) {
  const { rows, dropped } = review
  const frame = useFrame()
  const isPhone = frame === 'phone'
  const isWide = frame === 'wide'
  const isTouch = useStampedDensity() === 'touch'
  const showsHelp =
    source === 'paste' && (rows.length === 0 || dropped > 0 || rows.some((row) => row.shortened))

  const content = useRef<HTMLDivElement>(null)
  // A checkbox can send its row to another group, where it is a new element.
  const toggled = useRef<string | null>(null)
  useLayoutEffect(() => {
    if (toggled.current === null) return
    const key = toggled.current
    toggled.current = null
    if (!isFocusLost()) return
    content.current
      ?.querySelector<HTMLElement>(`[${ROW_KEY}="${key}"] input[type=checkbox]`)
      ?.focus({ preventScroll: true })
  })

  const latest = useLatest({ review, onEdit })
  const actions = useMemo(
    (): FoundTuneActions => ({
      setIncluded: (key, included) => {
        toggled.current = key
        latest.current.review.setIncluded(key, included)
      },
      change: (key, changes) => latest.current.review.changeTune(key, changes),
      edit: (key) => latest.current.onEdit(key),
    }),
    [latest],
  )

  // A phone has the columns on a page of their own.
  const choices = isPhone ? null : (columnsPage?.choices ?? null)
  const waitsForTitles =
    choices !== null && !choices.columns.some(({ target }) => target === 'title')
  return (
    <ReviewContext value={review}>
      <div ref={content}>
        {dropped > 0 && <p className="t-secondary text-secondary px-4 pt-4">{OVER_LIMIT_NOTE}</p>}
        {rows.length === 0 && !waitsForTitles && (
          <p className="t-body px-4 pt-4">{NO_TUNES_FOUND}</p>
        )}
        {showsHelp && <ImportHelp label={WHAT_CAN_I_PASTE} href={IMPORT_HELP_URL} />}
        {columnsPage && choices && (
          <SheetReview
            review={review}
            actions={actions}
            table={columnsPage.table}
            choices={choices}
            tableRows={tableRows}
            onChangeColumn={onChangeColumn}
            onHasColumnNames={onHasColumnNames}
          />
        )}
        {rows.length > 0 && isPhone && (
          <PhoneReview
            review={review}
            actions={actions}
            playlistService={playlistService}
            onSetForAll={onSetForAll}
          />
        )}
        {rows.length > 0 && !isPhone && !choices && (
          // A medium window has too little room for the photo beside the titles.
          <div
            className={isWide ? 'flex flex-row-reverse items-start gap-4' : 'flex flex-col-reverse'}
          >
            <div className={isWide ? 'min-w-0 flex-1' : ''}>
              <LargeReview
                review={review}
                actions={actions}
                playlistService={playlistService}
                note={isTouch ? TAP_TO_CHANGE : CLICK_TO_CHANGE}
                header={<FoundTuneTableHeader />}
                isBesidePhotos={photos.length > 0}
              />
            </div>
            {photos.length > 0 && (
              // Beside the tunes it stays while they scroll, to check each one against it.
              <div className={isWide ? 'sticky top-0 w-1/3 max-w-90 shrink-0 pt-4' : 'pt-4'}>
                <PagePhotos pages={photos} isOverTunes={!isWide} />
              </div>
            )}
          </div>
        )}
      </div>
    </ReviewContext>
  )
}

interface ListProps {
  review: ReviewSession
  actions: FoundTuneActions
  /** Set for a playlist, whose tunes are called tracks where they share a name. */
  playlistService?: PlaylistService
}

/** How the person changes what the columns of a table are imported as. */
interface SheetActions {
  onChangeColumn: (column: number, target: ColumnTarget) => void
  onHasColumnNames: (hasColumnNames: boolean) => void
}

/** Find what each row shows: the names of its controls, its own values, and its notes. */
function useRowTexts(review: ReviewSession, isPlaylist: boolean) {
  const { rows, rowsToWrite, played, changedInstruments, tuningAnswer } = review
  const nameOfPlace = isPlaylist ? trackOfList : tuneOfList
  const names = useMemo(() => accessibleNames(rows, nameOfPlace), [rows, nameOfPlace])
  // A merge can leave out a tuning that the row alone would keep.
  const notImported = useMemo(
    () => new Map(rowsToWrite.map(({ key, tune }) => [key, tune.notImported])),
    [rowsToWrite],
  )
  const answers = { played, changedInstruments, tuningAnswer }
  return {
    names,
    nameOfPlace,
    nameOfRow: (row: ReviewRow) => names.get(row.key) ?? nameOf(row),
    ownTune: (row: ReviewRow) => answeredTuning(row.tune, answers).tune,
    notes: (row: ReviewRow, tune: FoundTune, saysHardToRead: boolean) =>
      notesOf(row, notImported.get(row.key) ?? tune.notImported, saysHardToRead),
  }
}

/** What is wrong with a row, or was left out of it. */
function notesOf(row: ReviewRow, notImported: readonly string[], saysHardToRead: boolean): string {
  return [
    ...(needsTitle(row) ? [TITLE_REQUIRED] : []),
    ...(saysHardToRead && row.tune.hardToRead ? [HARD_TO_READ_NOTE] : []),
    ...(row.shortened ? [SHORTENED_NOTE] : []),
    ...(notImported.length > 0 ? [notImportedNote(notImported)] : []),
  ].join(' · ')
}

function PhoneReview({
  review,
  actions,
  playlistService,
  onSetForAll,
}: ListProps & { onSetForAll: () => void }) {
  const isPlaylist = playlistService !== undefined
  const { rows, questions, played, defaultStatus } = review
  const { names, nameOfRow, ownTune, notes } = useRowTexts(review, isPlaylist)
  const asking = new Set(questions.map(({ row }) => row))
  const others = rows.filter(({ key }) => !asking.has(key))
  const hardToRead = others.filter(({ tune }) => tune.hardToRead)
  const tunes = others.filter(({ tune }) => !tune.hardToRead)

  const drawRow = (row: ReviewRow) => {
    const tune = ownTune(row)
    return (
      <FoundTuneRow
        key={row.key}
        row={row}
        name={nameOfRow(row)}
        details={foundDetails(tune, played, tune.status ?? defaultStatus)}
        notes={notes(row, tune, false)}
        actions={actions}
      />
    )
  }
  const setForAll = (
    <Button
      label={SET_FOR_ALL}
      onPress={onSetForAll}
      {...{ [OPENER]: openerMark({ name: 'set_for_all' }) }}
    />
  )
  return (
    <>
      {playlistService && (
        <p className="t-body px-4 pt-4">{tracksFromText(rows.length, playlistService)}</p>
      )}
      <SameNameQuestions
        review={review}
        names={names}
        isPlaylist={isPlaylist}
        renderTitle={(row) => (
          <FoundTuneRow
            row={row}
            name={nameOfRow(row)}
            notes={notes(row, ownTune(row), true)}
            actions={actions}
          />
        )}
      />
      <TuningQuestion review={review} />
      {hardToRead.length > 0 && (
        <Group header={hardToReadHeader(hardToRead.length)}>{hardToRead.map(drawRow)}</Group>
      )}
      {tunes.length > 0 ? (
        <Group header={tunesHeader(tunes.length)} action={setForAll}>
          {tunes.map(drawRow)}
        </Group>
      ) : (
        <div className="flex justify-end pe-1 pt-6">{setForAll}</div>
      )}
    </>
  )
}

/** The review of a table: its columns, to check and change, over its tunes. */
function SheetReview({
  review,
  actions,
  table,
  choices,
  tableRows,
  onChangeColumn,
  onHasColumnNames,
}: ListProps &
  SheetActions & {
    table: FoundTable
    choices: ColumnChoices
    tableRows: readonly TableRow[]
  }) {
  const { columns: shown, rows } = useShownColumns(table, choices)
  const columns = useMemo(
    () => shown.map(({ name, choice }) => tuneColumn(choice.target, name)),
    [shown],
  )
  const otherRows = useMemo(() => rows.slice(0, IMPORT_LIMIT), [rows])
  const hasTitle = columns.some(({ target }) => target === 'title')
  const id = useId()
  const reasonId = (column: number) => `${id}-${column}`
  return (
    <LargeReview
      review={review}
      actions={actions}
      note={hasTitle ? CHECK_THE_COLUMNS : CHOOSE_TITLE_COLUMN}
      header={
        <SheetColumnsHeader
          shown={shown}
          columns={columns}
          reasonId={reasonId}
          onChange={onChangeColumn}
        />
      }
      sheet={{ columns, tableRows, otherRows }}
    >
      {shown.map(
        ({ name, reason }, index) =>
          reason && (
            <p key={index} id={reasonId(index)} className="t-secondary px-4 pt-2 wrap-anywhere">
              {columnReason(name, reason)}
            </p>
          ),
      )}
      <ColumnNamesSwitch isSelected={choices.headerRow !== null} onChange={onHasColumnNames} />
      <ImportHelp label={HELP_WITH_COLUMNS} href={COLUMNS_HELP_URL} />
    </LargeReview>
  )
}

/** What a table adds to the list of its tunes. */
interface SheetLayout {
  columns: readonly TuneColumn[]
  /** The table's row of each tune. */
  tableRows: readonly TableRow[]
  /** The rows to show while none of them gives a tune. */
  otherRows: readonly TableRow[]
}

function LargeReview({
  review,
  actions,
  playlistService,
  note,
  header,
  sheet,
  isBesidePhotos = false,
  children,
}: ListProps & {
  /** What to do with the tunes, under how many there are. */
  note: string
  header: ReactNode
  sheet?: SheetLayout
  /** True when photos have the place beside the tunes, so the questions go over them. */
  isBesidePhotos?: boolean
  /** Shows between the note and the tunes. */
  children?: ReactNode
}) {
  const isPlaylist = playlistService !== undefined
  const { rows, questions, tunings, turnsOn, played, defaultStatus } = review
  const { names, nameOfPlace, nameOfRow, ownTune, notes } = useRowTexts(review, isPlaylist)
  const isWide = useFrame() === 'wide'
  const columns = sheet?.columns
  const targets = useMemo(() => new Set(columns?.map(({ target }) => target)), [columns])
  /** What the row's columns do not show. */
  const detailsOf = (tune: FoundTune) => {
    if (!sheet) return otherDetails(tune, played)
    const others = withoutColumnValues(tune, targets)
    return foundDetails(others, played, others.status)
  }
  const hasQuestions =
    questions.length > 0 ||
    tunings.waiting.length > 0 ||
    tunings.assumed.length > 0 ||
    turnsOn.length > 0
  const pagesWithTunes = new Set(rows.flatMap(({ tune }) => tune.page ?? [])).size
  const isBesideQuestions = isWide && !isBesidePhotos
  return (
    // The questions come first for a keyboard and a screen reader, as Add waits for them.
    <div className={isBesideQuestions ? 'flex flex-row-reverse items-start gap-6' : ''}>
      {hasQuestions && (
        <div className={isBesideQuestions ? 'w-88 shrink-0' : ''}>
          <SameNameQuestions
            review={review}
            names={names}
            isPlaylist={isPlaylist}
            renderTitle={({ tune }) => (
              <p className="t-body px-4 pt-3 pb-1 font-semibold wrap-anywhere">
                {tune.title.trim()}
              </p>
            )}
          />
          <TuningQuestion review={review} />
        </div>
      )}
      <div className="min-w-0 flex-1">
        <div className="flex items-center gap-3 px-4 pt-4">
          <div className="min-w-0 flex-1">
            {rows.length > 0 && (
              <p className="t-body font-semibold">
                {playlistService
                  ? tracksFromText(rows.length, playlistService)
                  : tunesFoundText(rows.length, pagesWithTunes)}
              </p>
            )}
            <p className="t-body text-secondary">{note}</p>
          </div>
          {rows.length > 0 && <SetForAllButton review={review} />}
        </div>
        {children}
        <ButtonContext value={NO_BUTTON_PROPS}>
          <TableScroller columnCount={columns?.length ?? null}>
            <Group>
              {header}
              {rows.map((row, index) => {
                const tune = ownTune(row)
                const name = nameOfRow(row)
                return (
                  <FoundTuneTableRow
                    key={row.key}
                    row={row}
                    name={name}
                    titleLabel={
                      name === nameOf(row)
                        ? TITLE_FIELD
                        : repeatedTuneName(TITLE_FIELD, index + 1, nameOfPlace)
                    }
                    keyText={shortKeyText(tune)}
                    status={tune.status ?? defaultStatus}
                    details={detailsOf(tune)}
                    notes={notes(row, tune, true)}
                    actions={actions}
                    columns={columns}
                    tableRow={sheet?.tableRows[index]}
                  />
                )
              })}
              {sheet &&
                rows.length === 0 &&
                sheet.otherRows.map((tableRow) => (
                  <SheetRow key={tableRow.index} tableRow={tableRow} columns={sheet.columns} />
                ))}
            </Group>
          </TableScroller>
        </ButtonContext>
      </div>
    </div>
  )
}

/** Lets the table of a sheet scroll sideways on its own, as its columns cannot wrap. */
function TableScroller({
  columnCount,
  children,
}: {
  /** Null for the columns that always fit. */
  columnCount: number | null
  children: ReactNode
}) {
  if (columnCount === null) return children
  return (
    <div className="overflow-x-auto">
      <div style={{ minWidth: narrowestTable(columnCount) }}>{children}</div>
    </div>
  )
}

function SetForAllButton({ review }: { review: ReviewSession }) {
  const [isOpen, setOpen] = useState(false)
  const trigger = useRef<HTMLButtonElement>(null)
  return (
    <>
      <Button
        ref={trigger}
        variant="secondary"
        label={SET_FOR_ALL_BUTTON}
        aria-haspopup="dialog"
        aria-expanded={isOpen}
        onPress={() => setOpen(true)}
      />
      <PopoverDialog
        label={SET_FOR_ALL}
        triggerRef={trigger}
        isOpen={isOpen}
        onOpenChange={setOpen}
        placement="bottom end"
        className="w-96 max-w-full"
      >
        <SetForAllPage review={review} />
      </PopoverDialog>
    </>
  )
}
