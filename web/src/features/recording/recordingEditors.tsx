import { ChevronRight, MapPin, Plus } from 'lucide-react'
import { useCallback, useMemo, useRef, useState, type Ref } from 'react'
import { RECORDING_LIMITS } from '../../api/vocabulary'
import { updateRecording } from '../../commands/recordings'
import { useDb } from '../../db/DbProvider'
import { isRecordingPrecision } from '../../db/types'
import { isTuningKey, tuningKeyInstrument } from '../../domain/instruments'
import { blankToNull } from '../../text/blank'
import { recordedTime } from '../../text/format'
import { AttributesCard } from '../../ui/attributes/AttributesCard'
import { DateAddedLine } from '../../ui/attributes/DateAddedLine'
import {
  AttributeEditor,
  useAttributeEdit,
  useEditorSheetHeight,
  useEnterKey,
  type AttributeEdit,
  type StoredValues,
} from '../../ui/attributes/AttributeEditor'
import { useClosingEditor } from '../../ui/attributes/useClosingEditor'
import { useFocusWhenReplaced } from '../../ui/useFocusWhenReplaced'
import { Button } from '../../ui/Button'
import { ErrorLine } from '../../ui/ErrorLine'
import { useFailureReport, type ReportFailure } from '../../ui/useFailureReport'
import { deviceToday, type CalendarDay } from '../../ui/form/calendarDay'
import { NOT_SET } from '../../ui/fieldCopy'
import { Group } from '../../ui/form/Group'
import { NotesField } from '../../ui/form/NotesField'
import { DateCalendar, MonthGrid, YearGrid } from '../../ui/form/LazyDateControls'
import { SuggestField } from '../../ui/form/SuggestField'
import { TextField } from '../../ui/form/TextField'
import { TEXT_BUTTON_ROW } from '../../ui/form/FieldRow'
import { Menu } from '../../ui/Menu'
import { useAddDetailFocus, useAddEditorFrame } from '../../ui/attributes/useAddDetailFocus'
import { NamesEditorBody } from '../tune/NamesEditorBody'
import { ADD_DETAIL } from '../tune/attributeCopy'
import { isMode } from '../tune/keyMode'
import { KeyModeFields } from '../tune/tuneFieldRows'
import { TuningEditor, TuningMenu } from '../tune/TuningMenu'
import {
  addedDetailRow,
  isTuningRowId,
  tuningRowInstrument,
  type TuningRowId,
} from '../tune/tuningRows'
import { LocationMap } from '../../ui/LocationMap'
import { PageSection } from '../../ui/PageSection'
import { DAY_LABEL, MONTH_LABEL, YEAR_LABEL, type DateParts } from '../../ui/partialDate'
import { PressableRow } from '../../ui/PressableRow'
import { SegmentedChoice } from '../../ui/SegmentedChoice'
import { TunePickerSheet } from '../catalog/TunePickerSheet'
import { recentSources } from '../recordings/place'
import {
  calendarMonthOf,
  partsOf,
  recordedChoiceOf,
  recordedDraft,
  switchedParts,
  type RecordedChoice,
  type StoredDate,
} from '../recordings/recordedDateParts'
import { recordedAtNote } from '../recordings/recordingCopy'
import { linkToTuneName, LOCATION_LABEL, NOTES_LABEL } from '../recordings/recordingsCopy'
import { useAllRecordings } from '../recordings/useAllRecordings'
import { useFileRecording } from '../recordings/useFileRecording'
import { NO_INSTRUMENTS, useInstruments } from '../settings/useInstruments'
import type { RecordingView } from '../recordings/useRecordings'
import { LocationEditor } from './location/LocationEditor'
import {
  ADD_LOCATION,
  LINK_LABEL,
  LINK_TO_TUNE,
  LINKED_TUNE_LABEL,
  REMOVE_FROM_TUNE,
  SOURCE_HELP,
  SOURCE_LABEL,
} from './recordingPageCopy'
import {
  addableDetailLabel,
  addableRecordingDetails,
  recordingRows,
  type AddableRecordingDetail,
  type RecordingAttributeId,
} from './recordingRows'
import { RECORDED_HEADER } from '../stats/copy'
import { useRecordingAttributeWrite, type RecordingPatch } from './useRecordingAttributeWrite'
import type { RecordingLocation } from './useRecordingPageView'

type Edit = AttributeEdit<RecordingPatch>

/** The rows that open an editor of this page's own: a tuning row opens a menu instead. */
type RecordingEditorId = Exclude<RecordingAttributeId, 'tune' | TuningRowId>

/** The values the row editors compare their drafts with. The tune row opens the tune sheet. */
function storedPatch(view: RecordingView): StoredValues<RecordingPatch> {
  const { recording } = view
  return {
    player_names: recording.player_names,
    recorded_at: recording.recorded_at,
    recorded_precision: isRecordingPrecision(recording.recorded_precision)
      ? recording.recorded_precision
      : null,
    key: recording.key ?? null,
    mode: isMode(recording.mode) ? recording.mode : null,
    source_name: recording.source_name ?? null,
    source_url: recording.source_url ?? null,
  }
}

/**
 * A recording's Details, top to bottom: Link to Tune… while it has no tune, its detail rows
 * with Key, tunings, and Source only once set, and last in their box Add Detail…, which opens a
 * menu of the empty ones. Then its location or Add Location…, its notes, and the day it was
 * added. Each row, the location box, and each dashed button opens the editor for what it shows,
 * except a tuning or capo row, which opens its instrument's tuning menu. A row's editor saves on
 * every dismissal but Escape, and the notes save as they are typed.
 */
export function RecordingDetails({
  view,
  location,
}: {
  view: RecordingView
  location: RecordingLocation | null
}) {
  const db = useDb()
  const recordingId = view.recording.id
  const write = useRecordingAttributeWrite(recordingId)
  const reportNewTuneFailure = useFailureReport(write.setError)
  // Its own, so a refused location shows under the location rather than under the rows.
  const locationWrite = useRecordingAttributeWrite(recordingId)
  const editing = useClosingEditor<'tune' | 'location'>()
  const hasPlace = view.shownPlace != null || location !== null
  const linkButton = useRef<HTMLButtonElement>(null)
  const tuneRow = useRef<HTMLButtonElement | null>(null)
  const locationBox = useRef<HTMLButtonElement>(null)
  const addLocationButton = useRef<HTMLButtonElement>(null)
  // Filing swaps Link to Tune… for the tune row, and Remove from Tune swaps them back.
  const tuneFocus = useFocusWhenReplaced(() => tuneRow.current ?? linkButton.current, view.tuneId)
  // The box gives way to Add Location… as well, once its place is cleared.
  const locationFocus = useFocusWhenReplaced(
    () => locationBox.current ?? addLocationButton.current,
    hasPlace,
  )
  const openTune = () => {
    write.setError(null)
    editing.open('tune')
  }
  const openLocation = () => {
    locationFocus.arm(locationBox.current ?? addLocationButton.current)
    editing.open('location')
  }
  const adding = useClosingEditor<AddableRecordingDetail>()
  const loadedInstruments = useInstruments()
  const rows = recordingRows(view, {
    openTune,
    played: loadedInstruments,
  })
  const instruments = loadedInstruments ?? NO_INSTRUMENTS
  const addable = addableRecordingDetails(view.recording, instruments)
  const addTrigger = useRef<HTMLButtonElement>(null)
  const focus = useAddDetailFocus<AddableRecordingDetail>({
    addTrigger,
    shownRows: rows.map((row) => row.id).join(),
    addedRow: addedDetailRow,
    // With every detail set, nothing offers a cleared one, so the Recorded row takes focus.
    fallback: (rowButton) => rowButton('recorded'),
  })
  const { rowButtonRef: detailButtonRef } = focus
  const rowButtonRef = useCallback(
    (id: string, button: HTMLButtonElement | null) => {
      // The tune row's focus follows filing and unfiling on its own.
      if (id === 'tune') tuneRow.current = button
      else detailButtonRef(id, button)
    },
    [detailButtonRef],
  )
  const stored = storedPatch(view)
  const addingId = adding.editor?.id
  const addEditorFrame = useAddEditorFrame(addTrigger, adding, focus)
  const addRow = (addable.length > 0 || adding.editor) && (
    <div className={TEXT_BUTTON_ROW}>
      <Menu
        label={ADD_DETAIL}
        trigger={<Button ref={addTrigger} variant="text" icon={Plus} label={ADD_DETAIL} />}
        items={addable.map((id) => ({
          id,
          label: addableDetailLabel(id, instruments),
          onAction: () => {
            focus.beginAdd()
            adding.open(id)
          },
        }))}
      />
    </div>
  )
  return (
    <div className="flex flex-col">
      {!view.tuneId && (
        <div className="pb-8">
          <Button
            ref={linkButton}
            variant="add"
            icon={Plus}
            label={LINK_TO_TUNE}
            fullWidth
            onPress={() => {
              tuneFocus.arm(linkButton.current)
              openTune()
            }}
          />
        </div>
      )}
      <AttributesCard
        wraps
        rows={rows}
        emptyText={NOT_SET}
        stored={stored}
        onCommit={(patch) => void write.write(patch)}
        editorFor={(row) =>
          row.id !== 'tune' &&
          !isTuningRowId(row.id) && <RecordingEditorBody id={row.id} view={view} />
        }
        menuFor={(row) => {
          if (!isTuningRowId(row.id)) return undefined
          const instrument = tuningRowInstrument(row.id)
          return (anchor) => (
            <TuningMenu
              instrument={instrument}
              played={instruments}
              tunings={view.recording.tunings}
              onChange={(patch) => void write.writeTuning(instrument, patch)}
              {...anchor}
            />
          )
        }}
        error={write.error}
        rowButtonRef={rowButtonRef}
        footer={addRow}
      />
      {addingId &&
        (isTuningKey(addingId) ? (
          <TuningEditor
            key={addingId}
            instrument={tuningKeyInstrument(addingId)}
            played={instruments}
            tunings={view.recording.tunings}
            onChange={(patch) => {
              focus.markAdded(addingId)
              void write.writeTuning(tuningKeyInstrument(addingId), patch)
            }}
            {...addEditorFrame}
          />
        ) : (
          <AttributeEditor
            label={addableDetailLabel(addingId, instruments)}
            stored={stored}
            onCommit={(patch) => {
              focus.markAdded(addingId)
              void write.write(patch)
            }}
            {...addEditorFrame}
          >
            <RecordingEditorBody key={addingId} id={addingId} view={view} />
          </AttributeEditor>
        ))}
      {hasPlace ? (
        <PageSection title={LOCATION_LABEL}>
          <LocationBox
            ref={locationBox}
            place={view.shownPlace ?? null}
            location={location}
            onPress={openLocation}
          />
        </PageSection>
      ) : (
        <div className="pt-8">
          <Button
            ref={addLocationButton}
            variant="add"
            icon={MapPin}
            label={ADD_LOCATION}
            fullWidth
            onPress={openLocation}
          />
        </div>
      )}
      <ErrorLine error={locationWrite.error} place="field" />
      <PageSection title={NOTES_LABEL}>
        <NotesField
          label={NOTES_LABEL}
          notes={view.recording.notes ?? null}
          limit={RECORDING_LIMITS.notes}
          onSave={(notes) => updateRecording(db, recordingId, { notes })}
        />
      </PageSection>
      <DateAddedLine at={view.recording.added_at} className="border-default mt-8 border-t pt-3" />
      {editing.editor?.id === 'tune' && (
        <RecordingTuneSheet
          view={view}
          isOpen={editing.editor.open}
          onClose={() => editing.onOpenChange(false)}
          onClosed={editing.onClosed}
          reportCreateFailure={reportNewTuneFailure}
          onFile={(tuneId) => {
            // Opened from the tune row, which an unfiling then replaces with Link to Tune….
            if (tuneRow.current) tuneFocus.arm(tuneRow.current)
            void write.write({ tune_id: tuneId })
          }}
        />
      )}
      {editing.editor?.id === 'location' && (
        <LocationEditor
          view={view}
          isOpen={editing.editor.open}
          onOpenChange={editing.onOpenChange}
          onClosed={editing.onClosed}
          run={(save) => void locationWrite.run(save)}
        />
      )}
    </div>
  )
}

/**
 * Where the recording was made, as one button that opens the location editor: the map, then
 * the place's name and a saved location's address.
 */
function LocationBox({
  ref,
  place,
  location,
  onPress,
}: {
  ref?: Ref<HTMLButtonElement>
  place: string | null
  location: RecordingLocation | null
  onPress: () => void
}) {
  return (
    <PressableRow
      ref={ref}
      variant="plain"
      aria-label={place ? `${LOCATION_LABEL}, ${place}` : LOCATION_LABEL}
      aria-haspopup="dialog"
      onPress={onPress}
      className="border-default flex w-full flex-col gap-2 border p-2 text-start"
    >
      {location && (
        // Inert, so a press anywhere on the map is the box's own, and the map's links take no
        // focus inside the button.
        <div data-location-map inert className="w-full">
          <LocationMap
            lat={location.point.lat}
            lon={location.point.lon}
            accuracyM={location.point.accuracyM}
          />
        </div>
      )}
      <span className="flex min-h-(--target) items-center gap-3 px-2">
        <span className="flex min-w-0 flex-1 flex-col">
          {place && <span className="t-body text-primary break-words">{place}</span>}
          {location?.address && (
            <span className="t-secondary text-secondary ph-no-capture break-words">
              {location.address}
            </span>
          )}
        </span>
        <ChevronRight className="text-secondary size-4 shrink-0" aria-hidden />
      </span>
    </PressableRow>
  )
}

/** The body of the editor one row opens. Typed text is a draft; a pick saves and closes. */
function RecordingEditorBody({ id, view }: { id: RecordingEditorId; view: RecordingView }) {
  const edit = useAttributeEdit<RecordingPatch>()
  switch (id) {
    case 'players':
      return <NamesEditorBody field="players" initial={view.recording.player_names} />
    case 'recorded':
      return <RecordedBody view={view} edit={edit} />
    case 'key':
      return <KeyBody view={view} edit={edit} />
    case 'source':
      return <SourceBody view={view} edit={edit} />
  }
}

interface BodyProps {
  view: RecordingView
  edit: Edit
}

/**
 * The tune a recording is filed under: a pick or a new tune files it and closes, and the row
 * above the search unfiles it.
 */
function RecordingTuneSheet({
  view,
  isOpen,
  onClose,
  onClosed,
  onFile,
  reportCreateFailure,
}: {
  view: RecordingView
  isOpen: boolean
  onClose: () => void
  onClosed: () => void
  onFile: (tuneId: string | null) => void
  /** The page's own, since a create outlives this sheet. */
  reportCreateFailure: ReportFailure
}) {
  const file = useFileRecording(view.recording.id, 'recording', reportCreateFailure)
  return (
    <TunePickerSheet
      title={LINKED_TUNE_LABEL}
      isOpen={isOpen}
      onOpenChange={(open) => {
        if (!open) onClose()
      }}
      onClosed={onClosed}
      selection={{
        mode: 'single',
        chosenTuneId: view.tuneId,
        clear: view.tuneId ? { label: REMOVE_FROM_TUNE, onPress: () => onFile(null) } : undefined,
      }}
      search={file}
      onPick={(entry) => {
        if (entry.tune.id !== view.tuneId) onFile(entry.tune.id)
      }}
      onCreate={file.create}
      rowName={linkToTuneName}
    />
  )
}

/**
 * The key and its one mode, with the tune Key editor's controls. Picks are a draft, so a dismissal
 * but Escape saves them, and picking the key held clears it. A draft holds only what was picked,
 * so a mode this client does not know stays unless a mode is picked.
 */
function KeyBody({ view, edit }: BodyProps) {
  const { key, mode } = view.recording
  const [draft, setDraft] = useState<Pick<RecordingPatch, 'key' | 'mode'>>({})
  const change = (next: typeof draft) => {
    const merged = { ...draft, ...next }
    setDraft(merged)
    edit.onDraft(merged)
  }
  const shownKey = draft.key === undefined ? (key ?? null) : draft.key
  const shownMode = draft.mode === undefined ? (isMode(mode) ? mode : null) : draft.mode
  return (
    <KeyModeFields
      keyValue={shownKey}
      modes={[shownMode ?? '']}
      onKeyChange={(picked) => change({ key: picked })}
      onModeChange={(_, picked) => change({ mode: isMode(picked) ? picked : null })}
    />
  )
}

/** Where the recording came from, suggested from the user's other sources, and a page to open. */
function SourceBody({ view, edit }: BodyProps) {
  const recordings = useAllRecordings()
  const recordingId = view.recording.id
  const suggestions = useMemo(
    () => recentSources(recordings ?? [], recordingId),
    [recordings, recordingId],
  )
  const [source, setSource] = useState({
    name: view.recording.source_name ?? '',
    url: view.recording.source_url ?? '',
  })
  useEnterKey()
  const change = (next: typeof source) => {
    setSource(next)
    edit.onDraft({ source_name: blankToNull(next.name), source_url: blankToNull(next.url) })
  }
  return (
    <Group footer={SOURCE_HELP}>
      <SuggestField
        label={SOURCE_LABEL}
        value={source.name}
        suggestions={suggestions}
        maxLength={RECORDING_LIMITS.source_name}
        autoFocus
        onChange={(name) => change({ ...source, name })}
      />
      <TextField
        label={LINK_LABEL}
        value={source.url}
        inputMode="url"
        maxLength={RECORDING_LIMITS.source_url}
        onChange={(url) => change({ ...source, url })}
      />
    </Group>
  )
}

const RECORDED_CHOICES = [
  { id: 'day', label: DAY_LABEL },
  { id: 'month', label: MONTH_LABEL },
  { id: 'year', label: YEAR_LABEL },
] as const satisfies readonly { id: RecordedChoice; label: string }[]

const dayOf = ({ year, month, day }: DateParts): CalendarDay | null =>
  day ? { year: Number(year), month: Number(month), day: Number(day) } : null

const partsOfDay = (day: CalendarDay): DateParts => ({
  year: String(day.year),
  month: String(day.month),
  day: String(day.day),
})

/**
 * The recorded date as a day on the calendar, a month, or only a year, opened on the stored
 * precision. A pick updates the draft and stays open; a dismissal but Escape saves it.
 */
function RecordedBody({ view, edit }: BodyProps) {
  const { recorded_at: at, recorded_precision: precision } = view.recording
  const stored: StoredDate = {
    recorded_at: at,
    recorded_precision: isRecordingPrecision(precision) ? precision : null,
  }
  // Read once, so an editor left open past midnight keeps the day it opened with.
  const [latest] = useState(deviceToday)
  // On a phone the whole calendar and Clear Date show without a drag.
  useEditorSheetHeight('content')
  const [choice, setChoice] = useState(() => recordedChoiceOf(stored.recorded_precision))
  const [parts, setParts] = useState(() => partsOf(at, stored.recorded_precision))
  // Only the view the editor opens on takes the focus; a switch leaves it on the choice.
  const [switched, setSwitched] = useState(false)
  const hasDate = at !== null
  const pick = (next: DateParts) => {
    setParts(next)
    edit.onDraft(recordedDraft(next, choice, stored))
  }
  const clear = () => edit.done({ recorded_at: null, recorded_precision: null })
  const year = parts.year ? Number(parts.year) : null
  return (
    <div className="flex flex-col gap-3">
      <SegmentedChoice
        label={RECORDED_HEADER}
        segments={RECORDED_CHOICES}
        selected={choice}
        fill
        onChange={(next) => {
          const kept = switchedParts(parts, next)
          setChoice(next)
          setSwitched(true)
          setParts(kept)
          edit.onDraft(recordedDraft(kept, next, stored))
        }}
      />
      {choice === 'day' && (
        <>
          <DateCalendar
            label={RECORDED_HEADER}
            value={dayOf(parts)}
            opensOn={calendarMonthOf(parts)}
            latest={latest}
            autoFocus={!switched}
            canClear={hasDate}
            onPick={(day) => pick(partsOfDay(day))}
            // An incomplete typed day drops the draft, so a dismissal saves no earlier pick.
            onDraft={(day) => (day ? pick(partsOfDay(day)) : edit.onDraft(null))}
            onClear={clear}
          />
          {stored.recorded_precision === 'time' && at && Boolean(parts.day) && (
            <p className="t-secondary text-secondary">{recordedAtNote(recordedTime(at))}</p>
          )}
        </>
      )}
      {choice === 'month' && (
        <MonthGrid
          label={RECORDED_HEADER}
          value={year === null ? null : { year, month: parts.month ? Number(parts.month) : null }}
          latest={latest}
          autoFocus={!switched}
          canClear={hasDate}
          onPick={(pickedYear, month) =>
            pick({ year: String(pickedYear), month: String(month), day: '' })
          }
          onClear={clear}
        />
      )}
      {choice === 'year' && (
        <YearGrid
          label={RECORDED_HEADER}
          value={year}
          latest={latest}
          autoFocus={!switched}
          canClear={hasDate}
          onPick={(pickedYear) => pick({ year: String(pickedYear), month: '', day: '' })}
          onClear={clear}
        />
      )}
    </div>
  )
}
