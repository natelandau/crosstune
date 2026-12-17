import { useMemo, useState } from 'react'
import { MODES, TIME_SIGNATURES, TUNE_LIMITS, type Instrument } from '../../api/vocabulary'
import { CAPO_INSTRUMENTS, GENRES, PART_STRUCTURES } from '../../constants'
import { tuningKeyInstrument } from '../../domain/instruments'
import { useFrame } from '../../platform/frame'
import { NOT_SET } from '../../ui/fieldCopy'
import { Group } from '../../ui/form/Group'
import { deviceToday, storedDay, storedText } from '../../ui/form/calendarDay'
import { DateCalendar, preloadDateControls } from '../../ui/form/LazyDateControls'
import { Picker } from '../../ui/form/Picker'
import { asOptions } from '../../ui/form/pickerOptions'
import { SuggestField } from '../../ui/form/SuggestField'
import { TextField } from '../../ui/form/TextField'
import { KeyGrid } from '../../ui/KeyGrid'
import { KEY } from '../../ui/keyName'
import { useAnalytics } from '../../usage/AnalyticsProvider'
import { useCatalog } from '../catalog/useCatalog'
import { NameListField } from '../names/NameListField'
import { DETAIL_LABELS, DETAILS_FOOTER } from './detailFields'
import {
  useAttributeEdit,
  useEditorSheetHeight,
  useEnterKey,
  type AttributeEdit,
} from '../../ui/attributes/AttributeEditor'
import {
  attributeLabel,
  isPartModeId,
  partModeIndex,
  type EditorId,
  type PartModeId,
} from './attributeRows'
import { suggestionsFor } from './attributeSuggestions'
import { ModeRows, TuningRows } from './tuneFieldRows'
import {
  asTimeSignature,
  modeRows,
  partModeChanged,
  tuningValuesOf,
  valuesFromRows,
  type TuneFormValues,
} from './tuneFormValues'
import type { AttributePatch, AttributeWrite } from './useAttributeWrite'
import type { TuneView } from './useTune'

export interface AttributeEditorBodyProps {
  id: EditorId
  view: TuneView
  write: AttributeWrite
}

type BodyProps = Pick<AttributeEditorBodyProps, 'view'> & { edit: AttributeEdit<AttributePatch> }

/** What to run as a press on the row of editor `id` begins, to start loading its controls. */
// eslint-disable-next-line react-refresh/only-export-components
export const editorPreload = (id: EditorId): (() => void) | undefined =>
  id === 'learned_on' ? preloadDateControls : undefined

/**
 * The editor for one attribute: a pick saves at once and closes, unless the editor holds more to
 * set, such as a capo; typed text is reported as a draft. A body with typed text focuses its
 * first field as it opens.
 */
export function AttributeEditorBody({ id, view, write }: AttributeEditorBodyProps) {
  const edit = useAttributeEdit<AttributePatch>()
  const instrument = tuningKeyInstrument(id)
  if (instrument) {
    return <TuningBody instrument={instrument} view={view} write={write} edit={edit} />
  }
  if (isPartModeId(id)) return <PartModeBody id={id} view={view} edit={edit} />
  switch (id) {
    case 'key':
      return <KeyBody view={view} write={write} />
    case 'time_signature':
      return (
        <Picker
          label={DETAIL_LABELS.time_signature}
          value={view.tune.time_signature ?? null}
          options={asOptions(TIME_SIGNATURES)}
          emptyLabel={NOT_SET}
          autoFocus
          onChange={(value) => edit.done({ time_signature: asTimeSignature(value) })}
          onChoose={() => edit.done()}
        />
      )
    case 'learned_on':
      return <LearnedOnBody view={view} edit={edit} />
    case 'alternate_titles':
      return <AlternateTitlesBody view={view} edit={edit} />
    case 'tune_type':
    case 'part_structure':
    case 'genre':
      return <SuggestBody field={id} view={view} edit={edit} />
    case 'composer':
    case 'learned_from':
      return <NamesBody field={id} view={view} edit={edit} />
  }
}

function PartModeBody({ id, view, edit }: { id: PartModeId } & BodyProps) {
  const { modes } = valuesFromRows(view.tune, view.userTune)
  const index = partModeIndex(id)
  return (
    <Picker
      label={attributeLabel(id)}
      value={modes[index] || null}
      options={asOptions(MODES)}
      emptyLabel={NOT_SET}
      autoFocus
      onChange={(value) => edit.done({ modes: partModeChanged(modes, index, value ?? '') })}
      onChoose={() => edit.done()}
    />
  )
}

function KeyBody({ view, write }: Pick<AttributeEditorBodyProps, 'view' | 'write'>) {
  const frame = useFrame()
  const [key, setKey] = useState(view.tune.key ?? '')
  const [modes, setModes] = useState(() => valuesFromRows(view.tune, view.userTune).modes)
  // Each write carries both, so two quick picks never write one over the other.
  const save = (next: { key?: string; modes?: TuneFormValues['modes'] }) => {
    const patch = { key, modes, ...next }
    if (next.key !== undefined) setKey(next.key)
    if (next.modes) setModes(next.modes)
    write.write(patch)
  }
  return (
    <>
      <Group header={KEY} plain>
        {/* A popover sizes to its content, so an unbounded grid would lay every key in one row. */}
        <div className={frame === 'phone' ? undefined : 'w-72'}>
          <KeyGrid
            autoFocus
            value={key || null}
            onChange={(picked) => save({ key: picked ?? '' })}
          />
        </div>
      </Group>
      <Group>
        <ModeRows
          modes={modes}
          onChange={(index, mode) => save({ modes: partModeChanged(modes, index, mode) })}
          onAdd={() => setModes([...modeRows(modes), ''])}
        />
      </Group>
    </>
  )
}

function TuningBody({
  instrument,
  view,
  write,
  edit,
}: { instrument: Instrument; write: AttributeWrite } & BodyProps) {
  const [tunings, setTunings] = useState(() => valuesFromRows(view.tune, view.userTune).tunings)
  const entry = tuningValuesOf(tunings, instrument)
  useEnterKey()
  const change = (patch: Partial<typeof entry>) => {
    const next = { ...tunings, [instrument]: { ...entry, ...patch } }
    setTunings(next)
    edit.onDraft({ tunings: next })
    return next
  }
  return (
    <Group>
      <TuningRows
        instrument={instrument}
        entry={entry}
        autoFocus
        onChange={change}
        onPickTuning={(tuning) => {
          const tunings = change({ tuning })
          // An instrument that takes a capo keeps its editor open for the capo, as Key keeps
          // its open for the modes.
          if (CAPO_INSTRUMENTS[instrument]) write.write({ tunings })
          else edit.done({ tunings })
        }}
      />
    </Group>
  )
}

type SuggestAttribute = 'tune_type' | 'genre' | 'part_structure'

function SuggestBody({ field, view, edit }: { field: SuggestAttribute } & BodyProps) {
  const catalog = useCatalog()
  const [value, setValue] = useState(() => valuesFromRows(view.tune, view.userTune)[field])
  useEnterKey()
  const genre = view.tune.genre ?? ''
  const suggestions = useMemo(() => suggestionsFor(genre, catalog ?? []), [genre, catalog])
  const options: Record<SuggestAttribute, readonly string[]> = {
    tune_type: suggestions.types,
    genre: GENRES,
    part_structure: PART_STRUCTURES,
  }
  return (
    <Group>
      <SuggestField
        label={DETAIL_LABELS[field]}
        value={value}
        suggestions={options[field]}
        maxLength={TUNE_LIMITS[field]}
        autoFocus
        onChange={(next) => {
          setValue(next)
          edit.onDraft({ [field]: next })
        }}
        onPick={(picked) => edit.done({ [field]: picked })}
      />
    </Group>
  )
}

const NAMES_VALUE = { composer: 'composer_names', learned_from: 'learned_from_names' } as const

/**
 * Composer or Learned From as names. Each change goes to the draft at once, since a name typed
 * but not added is added as the editor closes, and the editor saves the draft it holds then.
 */
function NamesBody({ field, view, edit }: { field: keyof typeof NAMES_VALUE } & BodyProps) {
  const analytics = useAnalytics()
  const value = NAMES_VALUE[field]
  const [names, setNames] = useState(() => valuesFromRows(view.tune, view.userTune)[value])
  return (
    <NameListField
      label={DETAIL_LABELS[field]}
      names={names}
      onChange={(next) => {
        setNames(next)
        edit.onDraft({ [value]: next })
      }}
      onRenamed={({ scope }) => analytics.send('name_renamed', { scope, field })}
    />
  )
}

function AlternateTitlesBody({ view, edit }: BodyProps) {
  const [value, setValue] = useState(
    () => valuesFromRows(view.tune, view.userTune).alternate_titles,
  )
  useEnterKey()
  return (
    <Group footer={DETAILS_FOOTER}>
      <TextField
        label={DETAIL_LABELS.alternate_titles}
        value={value}
        autoFocus
        onChange={(next) => {
          setValue(next)
          edit.onDraft({ alternate_titles: next })
        }}
      />
    </Group>
  )
}

function LearnedOnBody({ view, edit }: BodyProps) {
  // Read once, so a calendar left open past midnight keeps the day it opened with.
  const [latest] = useState(deviceToday)
  // On a phone the whole calendar and Clear Date show without a drag.
  useEditorSheetHeight('content')
  return (
    <DateCalendar
      label={DETAIL_LABELS.learned_on}
      value={storedDay(view.userTune.learned_on)}
      latest={latest}
      autoFocus
      onPick={(day) => edit.done({ learned_on: storedText(day) })}
      onClear={() => edit.done({ learned_on: '' })}
      onDraft={(day) => edit.onDraft(day && { learned_on: storedText(day) })}
    />
  )
}
