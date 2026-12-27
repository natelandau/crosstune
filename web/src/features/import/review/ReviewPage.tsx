import { useLayoutEffect, useMemo, useRef, useState } from 'react'
import { ButtonContext } from 'react-aria-components'
import { useStampedDensity } from '../../../platform/density'
import { useFrame } from '../../../platform/frame'
import { Button } from '../../../ui/Button'
import { Group } from '../../../ui/form/Group'
import { isFocusLost } from '../../../ui/paneFocus'
import { PopoverDialog } from '../../../ui/PopoverDialog'
import { useLatest } from '../../../ui/useLatest'
import { TITLE_FIELD } from '../../tune/tuneFormCopy'
import { TITLE_REQUIRED } from '../../tune/tuneFormValues'
import type { FoundTune } from '../foundTune'
import {
  CLICK_TO_CHANGE,
  HARD_TO_READ_NOTE,
  hardToReadHeader,
  IMPORT_HELP_URL,
  NO_TUNES_FOUND,
  notImportedNote,
  OVER_LIMIT_NOTE,
  repeatedTuneName,
  SET_FOR_ALL,
  SET_FOR_ALL_BUTTON,
  SHORTENED_NOTE,
  TAP_TO_CHANGE,
  tunesFoundText,
  tunesHeader,
  WHAT_CAN_I_PASTE,
} from '../importCopy'
import { ImportHelp } from '../ImportHelp'
import { OPENER, openerMark } from '../openerMark'
import {
  FoundTuneRow,
  FoundTuneTableHeader,
  FoundTuneTableRow,
  ROW_KEY,
  type FoundTuneActions,
} from './FoundTuneRow'
import { ReviewContext } from './ReviewContext'
import { needsTitle, type ReviewRow } from './reviewModel'
import { accessibleNames, nameOf } from './rowNames'
import { SameNameQuestions } from './SameNameQuestions'
import { SetForAllPage } from './SetForAllPage'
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
  isPasted,
  onEdit,
  onSetForAll,
}: {
  review: ReviewSession
  /** True for a pasted list, whose rules a help page explains. */
  isPasted: boolean
  /** Open the page of one row, on a phone. */
  onEdit: (row: string) => void
  onSetForAll: () => void
}) {
  const { rows, dropped } = review
  const isPhone = useFrame() === 'phone'
  const showsHelp =
    isPasted && (rows.length === 0 || dropped > 0 || rows.some((row) => row.shortened))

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

  const List = isPhone ? PhoneReview : LargeReview
  return (
    <ReviewContext value={review}>
      <div ref={content}>
        {dropped > 0 && <p className="t-secondary text-secondary px-4 pt-4">{OVER_LIMIT_NOTE}</p>}
        {rows.length === 0 && <p className="t-body px-4 pt-4">{NO_TUNES_FOUND}</p>}
        {showsHelp && <ImportHelp label={WHAT_CAN_I_PASTE} href={IMPORT_HELP_URL} />}
        {rows.length > 0 && <List review={review} actions={actions} onSetForAll={onSetForAll} />}
      </div>
    </ReviewContext>
  )
}

interface ListProps {
  review: ReviewSession
  actions: FoundTuneActions
  onSetForAll: () => void
}

/** Find what each row shows: the names of its controls, its own values, and its notes. */
function useRowTexts(review: ReviewSession) {
  const { rows, rowsToWrite, played, changedInstruments, tuningAnswer } = review
  const names = useMemo(() => accessibleNames(rows), [rows])
  // A merge can leave out a tuning that the row alone would keep.
  const notImported = useMemo(
    () => new Map(rowsToWrite.map(({ key, tune }) => [key, tune.notImported])),
    [rowsToWrite],
  )
  const answers = { played, changedInstruments, tuningAnswer }
  return {
    names,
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

function PhoneReview({ review, actions, onSetForAll }: ListProps) {
  const { rows, questions, played, defaultStatus } = review
  const { names, nameOfRow, ownTune, notes } = useRowTexts(review)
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
      <SameNameQuestions
        review={review}
        names={names}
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

function LargeReview({ review, actions }: ListProps) {
  const { rows, questions, tunings, turnsOn, played, defaultStatus } = review
  const { names, nameOfRow, ownTune, notes } = useRowTexts(review)
  const isTouch = useStampedDensity() === 'touch'
  const isWide = useFrame() === 'wide'
  const hasQuestions =
    questions.length > 0 ||
    tunings.waiting.length > 0 ||
    tunings.assumed.length > 0 ||
    turnsOn.length > 0
  return (
    // The questions come first for a keyboard and a screen reader, as Add waits for them.
    <div className={isWide ? 'flex flex-row-reverse items-start gap-6' : ''}>
      {hasQuestions && (
        <div className={isWide ? 'w-88 shrink-0' : ''}>
          <SameNameQuestions
            review={review}
            names={names}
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
            <p className="t-body font-semibold">{tunesFoundText(rows.length)}</p>
            <p className="t-body text-secondary">{isTouch ? TAP_TO_CHANGE : CLICK_TO_CHANGE}</p>
          </div>
          <SetForAllButton review={review} />
        </div>
        <ButtonContext value={NO_BUTTON_PROPS}>
          <Group>
            <FoundTuneTableHeader />
            {rows.map((row, index) => {
              const tune = ownTune(row)
              const name = nameOfRow(row)
              return (
                <FoundTuneTableRow
                  key={row.key}
                  row={row}
                  name={name}
                  titleLabel={
                    name === nameOf(row) ? TITLE_FIELD : repeatedTuneName(TITLE_FIELD, index + 1)
                  }
                  keyText={shortKeyText(tune)}
                  status={tune.status ?? defaultStatus}
                  details={otherDetails(tune, played)}
                  notes={notes(row, tune, true)}
                  actions={actions}
                />
              )
            })}
          </Group>
        </ButtonContext>
      </div>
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
