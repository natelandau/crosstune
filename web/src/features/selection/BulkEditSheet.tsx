import { useCallback, useState } from 'react'
import { MODES, STATUSES, TIME_SIGNATURES, type Instrument } from '../../api/vocabulary'
import type { BulkPatch } from '../../commands/bulk'
import { STATUS_LABELS } from '../../constants'
import {
  EDIT_FIELD_LABELS,
  FIELD_KINDS,
  isNamesEdit,
  isNamesField,
  type EditField,
  type NamesField,
  type Summary,
  type TouchedValue,
} from './batchEdit'
import { EDIT_ONLY_CHANGED, editTunesTitle, MIXED, NO, SAVE_EDIT, YES } from './selectionCopy'
import { EDIT_LIMITS, editRowValue, useBulkEdit, type BulkEdit } from './useBulkEdit'
import { instrumentName, tuningLabel, type TuningKey } from '../../domain/instruments'
import { DETAILS_HEADER, STATUS_HEADER, TUNING_HEADER } from '../tune/tuneFormCopy'
import { formatLearnedOn } from '../tune/attributeRows'
import { NOT_SET } from '../../ui/fieldCopy'
import { KEY } from '../../ui/keyName'
import { ErrorLine } from '../../ui/ErrorLine'
import { Group } from '../../ui/form/Group'
import { storedDay, storedText } from '../../ui/form/calendarDay'
import { DateRow } from '../../ui/form/DateRow'
import { Picker, type PickerOption } from '../../ui/form/Picker'
import { asOptions } from '../../ui/form/pickerOptions'
import { SuggestField } from '../../ui/form/SuggestField'
import { KeyGrid } from '../../ui/KeyGrid'
import { Sheet } from '../../ui/Sheet'
import { useBackGuard } from '../../layout/backGuard'
import { primaryDisabled } from '../../ui/sheetPrimary'
import { useEndOnClose } from '../../ui/useEndOnClose'
import { useResetOnChange } from '../../ui/useResetOnChange'
import type { CatalogEntry } from '../../db/types'
import { NamesEditorRow } from '../tune/NamesEditorBody'
import { replaceName } from '../../text/names'

// No option can be this: options are stored values, which never hold a NUL.
const CLEAR = '\u0000clear'

const CLOSED: Partial<Record<EditField, PickerOption[]>> = {
  status: STATUSES.map((status) => ({ id: status, label: STATUS_LABELS[status] })),
  mode: asOptions(MODES),
  time_signature: asOptions(TIME_SIGNATURES),
  is_crooked: asOptions([YES, NO]),
}

/** What an untouched row reads when no one value fits every tune. */
const blankLabel = (summary: Summary) => (summary.kind === 'mixed' ? MIXED : NOT_SET)

/**
 * The tune form's fields over many tunes at once, as a full-height sheet on touch and a dialog
 * on pointer. Each row reads the value every tune shares, Not set, or Mixed, and only a row the
 * musician touches is written.
 */
export function BulkEditSheet(props: {
  isOpen: boolean
  /** The selected tunes, in screen order. */
  entries: readonly CatalogEntry[]
  instruments: ReadonlySet<Instrument>
  /** The caller's failed write. The sheet stays open so the edit can be tried again. */
  error: string | null
  /** True while the caller's write runs. */
  pending: boolean
  /** The sheet closed without applying anything. */
  onCancel: () => void
  /** Hands the caller the patch; the caller writes it and closes the sheet. */
  onApply: (patch: BulkPatch) => void | Promise<unknown>
}) {
  // Each open is a fresh body, so a date half typed in one open never reaches the next.
  const [opens, setOpens] = useState(props.isOpen ? 1 : 0)
  useResetOnChange(props.isOpen, () => {
    if (props.isOpen) setOpens((count) => count + 1)
  })
  return <BulkEditBody key={opens} {...props} />
}

function BulkEditBody({
  isOpen,
  entries,
  instruments,
  error,
  pending,
  onCancel,
  onApply,
}: Parameters<typeof BulkEditSheet>[0]) {
  const bulk = useBulkEdit({ open: isOpen, entries, instruments, pending, onApply, onCancel })
  const { summaries, touched, touch, tunings, details } = bulk
  useEndOnClose(bulk.closing, bulk.dismissed)
  const locked = bulk.touchedCount > 0 || pending
  // This body mounts anew at each open, so its guard is asked ahead of the selection's own.
  useBackGuard({ holds: (byApp) => isOpen && locked && !byApp })
  const row = (field: Exclude<EditField, TuningKey>) => (
    <EditRow key={field} field={field} bulk={bulk} label={EDIT_FIELD_LABELS[field]} />
  )
  return (
    <Sheet
      isOpen={isOpen && !bulk.closing}
      onOpenChange={(open) => {
        if (!open) bulk.cancel()
      }}
      title={editTunesTitle(entries.length)}
      height="full"
      locked={locked}
      primary={{
        label: SAVE_EDIT,
        onPress: bulk.save,
        isDisabled: primaryDisabled(bulk.canSave, pending),
      }}
    >
      <div className="pb-4">
        <p className="t-secondary text-secondary px-4 pt-3">{EDIT_ONLY_CHANGED}</p>
        <ErrorLine error={error} place="sheet" />
        <Group header={STATUS_HEADER}>{row('status')}</Group>
        <Group header={KEY} plain>
          <KeyRow summary={summaries.key} touched={touched.key} onTouch={(v) => touch('key', v)} />
        </Group>
        {tunings.length > 0 && (
          <Group header={TUNING_HEADER}>
            {tunings.map(({ field, instrument }) => (
              <EditRow
                key={field}
                field={field}
                bulk={bulk}
                label={tuningLabel(instrument, instruments)}
                rowLabel={instrumentName(instrument, instruments)}
              />
            ))}
          </Group>
        )}
        <Group header={DETAILS_HEADER}>
          {details
            .filter((field) => FIELD_KINDS[field] !== 'date')
            .map((field) =>
              isNamesField(field) ? <NamesRow key={field} field={field} bulk={bulk} /> : row(field),
            )}
        </Group>
        {details.includes('learned_on') && (
          <LearnedOnGroup
            summary={summaries.learned_on}
            touched={touched.learned_on}
            onTouch={(value) => touch('learned_on', value)}
          />
        )}
      </div>
    </Sheet>
  )
}

/**
 * One field as a picker for a closed choice or a suggestion field for an open one. Where the
 * tunes disagree the empty choice reads Mixed and keeps each tune's value, and Not set is a
 * choice of its own for a field that can be cleared.
 */
function EditRow({
  field,
  bulk,
  label,
  rowLabel,
}: {
  field: EditField
  bulk: BulkEdit
  label: string
  rowLabel?: string
}) {
  const summary = bulk.summaries[field]
  const touched = bulk.touched[field]
  const touch = (value: TouchedValue | undefined) => bulk.touch(field, value)
  const mixed = summary.kind === 'mixed'
  const value = editRowValue(summary, touched)
  const closed = CLOSED[field]

  if (closed) {
    const boolean = FIELD_KINDS[field] === 'boolean'
    // Status is always set and a yes or no column takes no null, so neither can be cleared.
    const clearable = !boolean && field !== 'status'
    const offerClear = clearable && mixed
    const chosen = isNamesEdit(value)
      ? null
      : typeof value === 'boolean'
        ? value
          ? YES
          : NO
        : value
          ? value
          : offerClear && touched !== undefined
            ? CLEAR
            : null
    return (
      <Picker
        label={label}
        value={chosen}
        options={offerClear ? [{ id: CLEAR, label: NOT_SET }, ...closed] : closed}
        emptyLabel={blankLabel(summary)}
        onChange={(id) => {
          if (id === null) touch(clearable && !mixed ? null : undefined)
          else if (id === CLEAR) touch(null)
          else touch(boolean ? id === YES : id)
        }}
      />
    )
  }

  const pick = bulk.picks[field]
  return (
    <SuggestField
      label={label}
      rowLabel={rowLabel}
      value={typeof value === 'string' ? value : ''}
      suggestions={pick?.options ?? []}
      maxLength={EDIT_LIMITS[field]}
      keep={
        mixed
          ? { label: MIXED, kept: touched === undefined, onKeep: () => touch(undefined) }
          : undefined
      }
      onChange={touch}
    />
  )
}

/**
 * Composer or Learned From as a Details row of the names every selected tune has, else Mixed or
 * Not set, that opens the tune page's name editor: a name added goes on every tune, a name
 * removed comes off every tune, and a name only some hold stays.
 */
function NamesRow({ field, bulk }: { field: NamesField; bulk: BulkEdit }) {
  const summary = bulk.summaries[field]
  const touched = bulk.touched[field]
  const shared = summary.kind === 'names' ? summary.names : []
  const names = isNamesEdit(touched) ? touched.names : shared
  // The shared names the editor opened with, which its edit is measured against.
  const [shown, setShown] = useState<readonly string[]>()
  const { namesRoom } = bulk
  const roomFor = useCallback(
    (edited: readonly string[]) => namesRoom(field, edited, shown),
    [namesRoom, field, shown],
  )
  return (
    <NamesEditorRow
      field={field}
      names={names}
      emptyText={bulk.hasNamesLeft(field) ? MIXED : undefined}
      onOpen={() => setShown(shared)}
      roomFor={roomFor}
      onChange={(next) => bulk.touchNames(field, next, shown)}
      onRenamed={({ scope, from, to }) => {
        if (scope !== 'everywhere') return
        bulk.renameNames(from, to)
        setShown((current) => current && replaceName(current, from, to))
      }}
    />
  )
}

/**
 * The key as the tune form's grid. Where the tunes disagree its empty choice reads Mixed and
 * keeps each tune's key; once a key is picked, pressing it again clears every tune's key.
 */
function KeyRow({
  summary,
  touched,
  onTouch,
}: {
  summary: Summary
  touched: TouchedValue | undefined
  onTouch: (value: TouchedValue | undefined) => void
}) {
  const value = editRowValue(summary, touched)
  const kept = touched === undefined && summary.kind === 'mixed'
  return (
    <KeyGrid
      value={typeof value === 'string' && value !== '' ? value : null}
      anyLabel={kept ? MIXED : NOT_SET}
      onChange={(key) => onTouch(key === null && kept ? undefined : key)}
    />
  )
}

/** Learned on, picked from a calendar. Mixed reads in the row until a date is picked or cleared. */
function LearnedOnGroup({
  summary,
  touched,
  onTouch,
}: {
  summary: Summary
  touched: TouchedValue | undefined
  onTouch: (value: TouchedValue | undefined) => void
}) {
  const value = editRowValue(summary, touched)
  const day = typeof value === 'string' ? storedDay(value) : null
  return (
    <Group>
      <DateRow
        label={EDIT_FIELD_LABELS.learned_on}
        value={day}
        text={day ? formatLearnedOn(storedText(day)) : null}
        emptyText={touched === undefined ? blankLabel(summary) : NOT_SET}
        canClear={day !== null || (touched === undefined && summary.kind === 'mixed')}
        onChange={(picked) => onTouch(picked && storedText(picked))}
      />
    </Group>
  )
}
