import { useState } from 'react'
import { INSTRUMENTS, TUNE_LIMITS, type Instrument, type Mode } from '../../../api/vocabulary'
import { ALL_KEYS, GENRES } from '../../../constants'
import { tuningInstruments } from '../../../domain/instruments'
import { NOT_SET } from '../../../ui/fieldCopy'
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
import type { ReviewSession } from './useReview'

/** A row's fields as a page of its own. Each change applies at once. */
export function EditFoundTunePage({ row, review }: { row: ReviewRow; review: ReviewSession }) {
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
        <Picker
          label={KEY}
          value={tune.key}
          options={ALL_KEYS.map((id) => ({ id, label: id, accessibleName: spokenKey(id) }))}
          emptyLabel={NOT_SET}
          onChange={(value) => review.changeTune(key, { key: value })}
        />
        <FoundTuneFields row={row} review={review} />
      </Group>
    </>
  )
}

/**
 * The rows for Mode, Genre, Type, Tuning, and Learned From of a found tune, inside a group's
 * card. Mount it when the row opens: the tuning fields it shows stay as they were then, so a
 * tuning that is typed does not change them.
 */
export function FoundTuneFields({ row, review }: { row: ReviewRow; review: ReviewSession }) {
  const { played, tunings } = review
  const catalog = useCatalog()
  const change = (changes: Partial<FoundTune>) => review.changeTune(row.key, changes)

  // A tuning that names no instrument shows on the instrument that it went to.
  const settled = tunings.rows.find(({ key }) => key === row.key)?.tune
  const isWaiting = tunings.waiting.includes(row.key)
  const tune = row.tune.looseTuning && settled && !isWaiting ? settled : row.tune
  const storedTunings = tuningsMapOf(tune)

  const [instruments] = useState(() =>
    isWaiting
      ? tuningInstruments(new Set(), { tunings: storedTunings })
      : tuningInstruments(played, { tunings: storedTunings }),
  )
  const [showsLooseTuning] = useState(
    isWaiting || instruments.length === 0 || Boolean(tune.looseTuning),
  )
  // A part's empty row is a step of the form, which a tune does not store.
  const [modes, setModes] = useState<(Mode | '')[]>(tune.modes)

  const changeModes = (next: (Mode | '')[]) => {
    setModes(next)
    change({ modes: next.filter((mode) => mode !== '') })
  }
  const changeTuning = (instrument: Instrument, values: Partial<TuningValues>) => {
    const { tuning, capo } = tuningPatchOf(values)
    change({
      ...(tuning !== undefined && {
        tunings: withValue(tune.tunings, instrument, values.tuning || null),
      }),
      ...(capo !== undefined && { capos: withValue(tune.capos, instrument, capo) }),
      // The settled tunings hold it now, on the instrument that it went to.
      ...(tune !== row.tune && {
        looseTuning: null,
        ...(tuning === undefined && { tunings: tune.tunings }),
      }),
    })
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
          value={row.tune.looseTuning ?? ''}
          maxLength={TUNE_LIMITS.tuning}
          onChange={(looseTuning) => change({ looseTuning: looseTuning || null })}
        />
      )}
      {instruments.map((instrument) => (
        <TuningRows
          key={instrument}
          instrument={instrument}
          played={played}
          entry={tuningValuesFrom({
            tuning: tune.tunings[instrument] ?? null,
            capo: tune.capos[instrument] ?? null,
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

/** The values with one instrument's set, or left out when it has none. */
function withValue<Value>(
  values: Partial<Record<Instrument, Value>>,
  instrument: Instrument,
  value: Value | null,
): Partial<Record<Instrument, Value>> {
  const next: Partial<Record<Instrument, Value>> = {}
  for (const one of INSTRUMENTS) {
    const held = one === instrument ? value : values[one]
    if (held !== null && held !== undefined) next[one] = held
  }
  return next
}
