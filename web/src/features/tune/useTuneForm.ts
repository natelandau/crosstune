import { useMemo, useRef, useState } from 'react'
import { useAnalytics } from '../../usage/AnalyticsProvider'
import type { Instrument } from '../../api/vocabulary'
import { updateTuneEntry } from '../../commands/tunes'
import { useDb } from '../../db/DbProvider'
import { useAction } from '../../ui/useAction'
import { useCatalog } from '../catalog/useCatalog'
import { instrumentsFrom, tuningInstruments } from '../../domain/instruments'
import { NO_INSTRUMENTS } from '../settings/useInstruments'
import { useSettingsRow } from '../settings/useSettingsRow'
import {
  emptyValues,
  inputsFromValues,
  modeRows,
  partModeChanged,
  TITLE_REQUIRED,
  timeSignatureChanged,
  tuningValuesOf,
  typeChanged,
  unknownModeCount,
  valuesFromRows,
  type TuneFormValues,
  type TuningValues,
} from './tuneFormValues'
import { reportEdit } from './useAttributeWrite'
import { orderedTypes } from './tuneTypes'
import { replaceName } from '../../text/names'

export interface UseTuneFormOptions {
  /** The tune to edit, looked up in the catalog. */
  tuneId: string
  onSaved: (tuneId: string, result: { userTuneId: string }) => void
  /** False pauses the catalog read while a form that outlives its opens is closed. */
  enabled?: boolean
}

/** What a form holds that a field's own value does not: which of them the player has changed. */
export type TuneFormTouched = Partial<Record<keyof TuneFormValues, boolean>>

export interface TuneFormErrors {
  title?: string
}

/** The save's work once it starts, or why it did not. */
export type SaveStart = Promise<void> | 'invalid' | 'ignored'

export interface TuneForm {
  /** False until the instruments and the edited tune have loaded; the form is then seeded. */
  ready: boolean
  /** The tune to edit is not in the catalog, because it never was or has since been deleted. */
  missing: boolean
  values: TuneFormValues
  /** Sets a field, applying the rules a field carries: a type fills the time signature. */
  set: <K extends keyof TuneFormValues>(field: K, value: TuneFormValues[K]) => void
  touched: TuneFormTouched
  /** Counts a field as the player's own without a change, for a pick of the value shown. */
  touch: (field: keyof TuneFormValues) => void
  setTuning: (instrument: Instrument, patch: Partial<TuningValues>) => void
  setPartMode: (index: number, value: string) => void
  /**
   * Carries a rename made everywhere into every list of names the form holds, so a save never
   * writes the old spelling back over the rename.
   */
  renameName: (from: string, to: string) => void
  addPartMode: () => void
  /** The tune's stored modes this client does not know, which take part places too. */
  unknownModes: number
  /** Decided when the form opens, so a field never disappears mid-edit. */
  visibleFields: { tunings: readonly Instrument[] }
  /** The instruments the musician plays, which can be fewer than the tunings shown. */
  played: ReadonlySet<Instrument>
  /** The genre's types first, then the catalog's by use, then the rest. */
  typeSuggestions: string[]
  /** Valid and not saving. */
  canSave: boolean
  pending: boolean
  /** Rejections of the fields, set by a save attempt and cleared by editing the field. */
  errors: TuneFormErrors
  /** The last write's rejection. */
  error: string | null
  /**
   * Starts the save and returns its work: 'invalid' when a field refuses it, 'ignored' while one
   * is running.
   */
  save: () => SaveStart
  /** Starts the form over from its tune, for a form that opens again without remounting. */
  reset: () => void
}

export function useTuneForm(options: UseTuneFormOptions): TuneForm {
  const { tuneId, onSaved, enabled = true } = options
  const db = useDb()
  const analytics = useAnalytics()
  const catalog = useCatalog(enabled)
  const settings = useSettingsRow()
  const instruments = useMemo(
    () => (settings === undefined ? undefined : instrumentsFrom(settings)),
    [settings],
  )
  const entry = catalog?.find((e) => e.tune.id === tuneId)
  const missing = entry === undefined && catalog !== undefined
  const { error, pending, attempt, clear } = useAction()

  const [values, setValues] = useState<TuneFormValues>(emptyValues)
  const [tunings, setTunings] = useState<Instrument[]>([])
  const [touched, setTouched] = useState<TuneFormTouched>({})
  const [errors, setErrors] = useState<TuneFormErrors>({})
  const [seeded, setSeeded] = useState(false)
  // Counts opens of the form, so a save started in an earlier one never blocks this one.
  const [opens, setOpens] = useState(0)
  // The open a save started in, as a ref because two submits in one tick read the same render.
  const savingIn = useRef<number | null>(null)
  // The same fact as a value, because a render may not read the ref.
  const [startedIn, setStartedIn] = useState<number | null>(null)

  const reset = () => {
    setValues(entry ? valuesFromRows(entry.tune, entry.userTune) : emptyValues())
    setTunings(tuningInstruments(instruments ?? NO_INSTRUMENTS, entry?.tune ?? null))
    setTouched({})
    setErrors({})
    clear()
    setOpens((count) => count + 1)
    setSeeded(true)
  }

  const ready = instruments !== undefined && entry !== undefined
  if (enabled && !seeded && ready) reset()

  const touch = (field: keyof TuneFormValues) =>
    setTouched((current) => ({ ...current, [field]: true }))

  const set: TuneForm['set'] = (field, value) => {
    touch(field)
    if (field === 'title') setErrors((current) => ({ ...current, title: undefined }))
    if (field === 'tune_type') {
      setValues((current) => typeChanged(current, String(value)))
    } else if (field === 'time_signature') {
      setValues((current) =>
        timeSignatureChanged(current, value as TuneFormValues['time_signature']),
      )
    } else {
      setValues((current) => ({ ...current, [field]: value }))
    }
  }

  const setTuning: TuneForm['setTuning'] = (instrument, patch) => {
    touch('tunings')
    setValues((current) => ({
      ...current,
      tunings: {
        ...current.tunings,
        [instrument]: { ...tuningValuesOf(current.tunings, instrument), ...patch },
      },
    }))
  }

  const setPartMode: TuneForm['setPartMode'] = (index, value) => {
    touch('modes')
    setValues((current) => ({ ...current, modes: partModeChanged(current.modes, index, value) }))
  }

  const renameName: TuneForm['renameName'] = (from, to) =>
    setValues((current) => ({
      ...current,
      composer_names: replaceName(current.composer_names, from, to),
      learned_from_names: replaceName(current.learned_from_names, from, to),
    }))

  const addPartMode = () => {
    touch('modes')
    setValues((current) => ({ ...current, modes: [...modeRows(current.modes), ''] }))
  }

  const typeSuggestions = useMemo(
    () => orderedTypes(values.genre, catalog ?? []),
    [catalog, values.genre],
  )

  const fieldErrors: TuneFormErrors = {
    title: values.title.trim() === '' ? TITLE_REQUIRED : undefined,
  }
  const valid = !fieldErrors.title
  const writable = seeded && entry !== undefined

  const save = (): SaveStart => {
    if (!writable || !entry || savingIn.current === opens) return 'ignored'
    const { tune, userTune } = inputsFromValues(values, entry)
    if (!valid) {
      // A rejection from an earlier attempt no longer describes this form.
      clear()
      setErrors(fieldErrors)
      return 'invalid'
    }
    savingIn.current = opens
    setStartedIn(opens)
    setErrors({})
    return attempt(
      async () => {
        try {
          await updateTuneEntry(
            db,
            { tuneId: entry.tune.id, userTuneId: entry.userTune.id },
            tune,
            userTune,
          )
        } catch (caught) {
          savingIn.current = null
          setStartedIn(null)
          throw caught
        }
        reportEdit(analytics, entry, tune, userTune)
      },
      () => onSaved(entry.tune.id, { userTuneId: entry.userTune.id }),
    )
  }

  return {
    ready,
    missing,
    values,
    set,
    touched,
    touch,
    setTuning,
    setPartMode,
    renameName,
    addPartMode,
    unknownModes: entry ? unknownModeCount(entry.tune) : 0,
    visibleFields: { tunings },
    played: instruments ?? NO_INSTRUMENTS,
    typeSuggestions,
    canSave: valid && !pending && writable && startedIn !== opens,
    pending,
    errors,
    error,
    save,
    reset,
  }
}
