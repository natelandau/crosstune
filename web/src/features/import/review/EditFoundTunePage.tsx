import { useState } from 'react'
import { TUNE_LIMITS, type Instrument, type Mode } from '../../../api/vocabulary'
import { ALL_KEYS, GENRES } from '../../../constants'
import { tuningInstruments } from '../../../domain/instruments'
import { NOT_SET } from '../../../ui/fieldCopy'
import { FIELD_LABEL, FIELD_ROW } from '../../../ui/form/FieldRow'
import { Group } from '../../../ui/form/Group'
import { Picker } from '../../../ui/form/Picker'
import { StatusSegmentedControl } from '../../../ui/form/StatusSegmentedControl'
import { SuggestField } from '../../../ui/form/SuggestField'
import { TextField } from '../../../ui/form/TextField'
import { KEY, spokenKey } from '../../../ui/keyName'
import { useCatalog } from '../../catalog/useCatalog'
import { DETAIL_LABELS } from '../../tune/detailFields'
import { NamesEditorRow } from '../../tune/NamesEditorBody'
import { STATUS_HEADER, TITLE_FIELD, TUNE_TITLE_LABEL } from '../../tune/tuneFormCopy'
import { ModeRows, TuningRows } from '../../tune/tuneFieldRows'
import {
  partModeChanged,
  tuningPatchOf,
  tuningValuesFrom,
  type TuningValues,
} from '../../tune/tuneFormValues'
import { orderedTypes } from '../../tune/tuneTypes'
import type { FoundTune } from '../foundTune'
import { TUNING_LABEL } from '../importCopy'
import { PhotoCrop } from './PhotoCrop'
import { tuningsMapOf } from './planImport'
import type { ReviewRow } from './reviewModel'
import { answeredTuning, tuningChanges, type AnsweredTuning } from './tunings'
import type { ReviewSession } from './useReview'

interface FieldProps {
  row: ReviewRow
  review: ReviewSession
}

/** A row's fields as a page of its own. Each change applies at once. */
export function EditFoundTunePage({ row, review }: FieldProps) {
  const { tune, key } = row
  return (
    <>
      <PhotoCrop page={tune.page} position={tune.position} />
      <Group>
        <TextField
          standalone
          label={TITLE_FIELD}
          placeholder={TUNE_TITLE_LABEL}
          value={tune.title}
          maxLength={TUNE_LIMITS.title}
          onChange={(title) => review.changeTune(key, { title })}
        />
      </Group>
      <Group header={STATUS_HEADER} plain>
        <StatusSegmentedControl
          label={STATUS_HEADER}
          value={tune.status ?? review.defaultStatus}
          onChange={(status) => review.changeTune(key, { status })}
        />
      </Group>
      <Group>
        <KeyField row={row} review={review} />
        <FoundTuneFields row={row} review={review} />
      </Group>
    </>
  )
}

/** The status of a found tune as a row, for a table that has no column for it. */
export function StatusField({ row, review }: FieldProps) {
  return (
    <div className={`${FIELD_ROW} flex-wrap justify-between gap-y-2 py-2`}>
      <span className={FIELD_LABEL}>{STATUS_HEADER}</span>
      <StatusSegmentedControl
        label={STATUS_HEADER}
        value={row.tune.status ?? review.defaultStatus}
        onChange={(status) => review.changeTune(row.key, { status })}
      />
    </div>
  )
}

/** The key of a found tune as a row. */
export function KeyField({ row, review }: FieldProps) {
  return (
    <Picker
      label={KEY}
      value={row.tune.key}
      options={ALL_KEYS.map((id) => ({ id, label: id, accessibleName: spokenKey(id) }))}
      emptyLabel={NOT_SET}
      onChange={(key) => review.changeTune(row.key, { key })}
    />
  )
}

/** The tuning fields that a tune shows. */
interface TuningFields {
  instruments: readonly Instrument[]
  /** True for the field of a tuning that names no instrument. */
  showsLooseTuning: boolean
}

function tuningFieldsOf(
  { tune, given, isWaiting }: AnsweredTuning,
  played: ReadonlySet<Instrument>,
): TuningFields {
  const instruments = tuningInstruments(isWaiting ? new Set() : played, {
    tunings: tuningsMapOf(tune),
  })
  // A person who imports no tunings gets no field whose text Add would leave out.
  const showsLooseTuning = isWaiting || (instruments.length === 0 && given !== 'none')
  return { instruments, showsLooseTuning }
}

/**
 * Choose the tuning fields of a row. They follow each answer about its tuning. A change made in
 * the fields never adds or removes one, so a field stays while the person types in it.
 */
function useTuningFields(answered: AnsweredTuning, played: ReadonlySet<Instrument>) {
  const answers = [answered.given, ...played].join()
  const [shown, setShown] = useState(() => ({
    fields: tuningFieldsOf(answered, played),
    answers,
    isOwnChange: false,
  }))
  if (shown.isOwnChange || shown.answers !== answers) {
    const fields = shown.isOwnChange ? shown.fields : tuningFieldsOf(answered, played)
    setShown({ fields, answers, isOwnChange: false })
  }
  return {
    ...shown.fields,
    /** Call it beside a change made in the fields, which can also change the answers. */
    keepFields: () => setShown((current) => ({ ...current, isOwnChange: true })),
  }
}

/**
 * The rows for Mode, Genre, Type, Tuning, and Learned From of a found tune, inside a group's
 * card. They show and change the row's own values, not what merged into it.
 */
export function FoundTuneFields({ row, review }: FieldProps) {
  const { played } = review
  const { tune } = row
  const catalog = useCatalog()
  const change = (changes: Partial<FoundTune>) => review.changeTune(row.key, changes)

  const answered = answeredTuning(tune, review)
  const { instruments, showsLooseTuning, keepFields } = useTuningFields(answered, played)
  // While its own field shows a loose tuning, or no tuning is imported, it stays as it was found.
  const tuned = showsLooseTuning || answered.given === 'none' ? tune : answered.tune
  // A part's empty row is a step of the form, which a tune does not store.
  const [modes, setModes] = useState<(Mode | '')[]>(tune.modes)

  const changeModes = (next: (Mode | '')[]) => {
    setModes(next)
    change({ modes: next.filter((mode) => mode !== '') })
  }
  const changeTuning = (instrument: Instrument, values: Partial<TuningValues>) => {
    const { tuning, capo } = tuningPatchOf(values)
    keepFields()
    change(
      tuningChanges(tuned, instrument, {
        tuning: tuning === undefined ? undefined : values.tuning || null,
        capo,
      }),
    )
  }

  return (
    <>
      <ModeRows
        modes={modes}
        onChange={(index, mode) => changeModes(partModeChanged(modes, index, mode))}
        onAdd={() => setModes([...modes, ''])}
      />
      <SuggestField
        label={DETAIL_LABELS.genre}
        value={tune.genre ?? ''}
        suggestions={GENRES}
        maxLength={TUNE_LIMITS.genre}
        onChange={(genre) => change({ genre: genre || null })}
      />
      <SuggestField
        label={DETAIL_LABELS.tune_type}
        value={tune.tuneType ?? ''}
        suggestions={orderedTypes(tune.genre ?? '', catalog ?? [])}
        maxLength={TUNE_LIMITS.tune_type}
        onChange={(type) => change({ tuneType: type || null })}
      />
      {showsLooseTuning && (
        <TextField
          label={TUNING_LABEL}
          value={tune.looseTuning ?? ''}
          maxLength={TUNE_LIMITS.tuning}
          onChange={(looseTuning) => {
            keepFields()
            change({ looseTuning: looseTuning || null })
          }}
        />
      )}
      {instruments.map((instrument) => (
        <TuningRows
          key={instrument}
          instrument={instrument}
          played={played}
          entry={tuningValuesFrom({
            tuning: tuned.tunings[instrument] ?? null,
            capo: tuned.capos[instrument] ?? null,
          })}
          onChange={(values) => changeTuning(instrument, values)}
        />
      ))}
      <NamesEditorRow
        field="learned_from"
        names={tune.learnedFromNames}
        onChange={(learnedFromNames) => change({ learnedFromNames })}
        onRenamed={({ from, to, scope }) => {
          if (scope === 'everywhere') review.renameLearnedFrom(from, to)
        }}
      />
    </>
  )
}
