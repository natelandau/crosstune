import { Plus } from 'lucide-react'
import { MODES, TUNE_LIMITS, type Instrument } from '../../api/vocabulary'
import { CAPO_FRETS, CAPO_INSTRUMENTS, TUNINGS } from '../../constants'
import { capoLabel, instrumentName, tuningLabel } from '../../domain/instruments'
import { useFrame } from '../../platform/frame'
import { NOT_SET } from '../../ui/fieldCopy'
import { Group } from '../../ui/form/Group'
import { KeyGrid } from '../../ui/KeyGrid'
import { KEY } from '../../ui/keyName'
import { Button } from '../../ui/Button'
import { TEXT_BUTTON_ROW } from '../../ui/form/FieldRow'
import { Picker } from '../../ui/form/Picker'
import { asOptions } from '../../ui/form/pickerOptions'
import { SuggestField } from '../../ui/form/SuggestField'
import { NONE_CHOICE } from './attributeCopy'
import { ADD_PART_MODE, PART_MODE_LABELS } from './detailFields'
import { canAddPartMode, modeRows, type TuneFormValues, type TuningValues } from './tuneFormValues'

/**
 * One mode per part, then a row that adds the next part's while there is one to add. The tune
 * form and the key editors show the same rows. Without `onAdd`, no row adds another part's mode.
 */
export function ModeRows({
  modes,
  unknownModes = 0,
  onChange,
  onAdd,
}: {
  modes: TuneFormValues['modes']
  /** Stored modes this client does not know, which take part places too. */
  unknownModes?: number
  onChange: (index: number, mode: string) => void
  onAdd?: () => void
}) {
  return (
    <>
      {modeRows(modes).map((mode, index) => (
        <Picker
          key={PART_MODE_LABELS[index]}
          label={PART_MODE_LABELS[index]!}
          value={mode || null}
          options={asOptions(MODES)}
          emptyLabel={NOT_SET}
          onChange={(value) => onChange(index, value ?? '')}
        />
      ))}
      {onAdd && canAddPartMode(modes, unknownModes) && (
        <div className={TEXT_BUTTON_ROW}>
          <Button variant="text" icon={Plus} label={ADD_PART_MODE} onPress={onAdd} />
        </div>
      )}
    </>
  )
}

/**
 * A key editor's body: the key grid over the mode rows. The tune's Key editor and a recording's
 * show the same controls; a recording, which has one mode, passes no `onAddMode`.
 */
export function KeyModeFields({
  keyValue,
  modes,
  unknownModes,
  onKeyChange,
  onModeChange,
  onAddMode,
}: {
  keyValue: string | null
  modes: TuneFormValues['modes']
  unknownModes?: number
  onKeyChange: (key: string | null) => void
  onModeChange: (index: number, mode: string) => void
  onAddMode?: () => void
}) {
  const frame = useFrame()
  return (
    <>
      <Group header={KEY} plain>
        {/* A popover sizes to its content, so an unbounded grid would lay every key in one row. */}
        <div className={frame === 'phone' ? undefined : 'w-72'}>
          <KeyGrid autoFocus value={keyValue} onChange={onKeyChange} />
        </div>
      </Group>
      <Group>
        <ModeRows
          modes={modes}
          unknownModes={unknownModes}
          onChange={onModeChange}
          onAdd={onAddMode}
        />
      </Group>
    </>
  )
}

/** An instrument's tuning, with its capo for an instrument that takes one. */
export function TuningRows({
  instrument,
  played,
  entry,
  autoFocus = false,
  onChange,
  onPickTuning,
}: {
  instrument: Instrument
  /** The instruments the musician plays, which decide what a banjo is called. */
  played: ReadonlySet<Instrument>
  entry: TuningValues | undefined
  autoFocus?: boolean
  onChange: (patch: Partial<TuningValues>) => void
  /** Called when the tuning is picked from its suggestions rather than typed. */
  onPickTuning?: (tuning: string) => void
}) {
  return (
    <>
      <SuggestField
        label={tuningLabel(instrument, played)}
        rowLabel={instrumentName(instrument, played)}
        value={entry?.tuning ?? ''}
        suggestions={TUNINGS[instrument]}
        maxLength={TUNE_LIMITS.tuning}
        autoFocus={autoFocus}
        onChange={(tuning) => onChange({ tuning })}
        onPick={onPickTuning}
      />
      {CAPO_INSTRUMENTS[instrument] && (
        <Picker
          label={capoLabel(instrument, played)}
          value={entry?.capo || null}
          options={asOptions(CAPO_FRETS)}
          emptyLabel={NONE_CHOICE}
          onChange={(capo) => onChange({ capo: capo ?? '' })}
        />
      )}
    </>
  )
}
