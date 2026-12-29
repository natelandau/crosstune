import { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import { MODES, TIME_SIGNATURES, TUNE_LIMITS, type Instrument } from '../../api/vocabulary'
import type { BulkPatch } from '../../commands/bulk'
import { GENRES, PART_STRUCTURES, QUICK_KEYS, TUNE_TYPES, TUNINGS } from '../../constants'
import { useResetOnChange } from '../../ui/useResetOnChange'
import { byTuningKey, isTuningKey, type TuningKey } from '../../domain/instruments'
import {
  EDIT_FIELDS,
  hasNamesLeft,
  isNamesEdit,
  isUnchanged,
  namesRoom,
  renamedEdit,
  summarize,
  toPatch,
  tuningInstrument,
  visibleEditFields,
  type EditField,
  type NamesField,
  type Summary,
  type Touched,
  type TouchedValue,
} from './batchEdit'
import type { CatalogEntry } from '../../db/types'

/** A field's choices, and whether it takes a value outside them. */
export interface EditPick {
  options: readonly string[]
  other: boolean
}

const PICKS: Partial<Record<EditField, EditPick>> = {
  key: { options: QUICK_KEYS, other: true },
  mode: { options: MODES, other: false },
  ...byTuningKey((instrument) => ({ options: TUNINGS[instrument], other: true })),
  genre: { options: GENRES, other: true },
  tune_type: { options: TUNE_TYPES, other: true },
  time_signature: { options: TIME_SIGNATURES, other: false },
  part_structure: { options: PART_STRUCTURES, other: true },
}

/** The longest value each free-text field takes. */
export const EDIT_LIMITS: Partial<Record<EditField, number>> = {
  ...TUNE_LIMITS,
  ...byTuningKey(() => TUNE_LIMITS.tuning),
}

/** The touched value once the row is touched, the shared value when every tune agrees, else none. */
export function editRowValue(summary: Summary, touched: TouchedValue | undefined): TouchedValue {
  if (touched !== undefined) return touched
  return summary.kind === 'shared' ? summary.value : null
}

export interface BulkEditOptions {
  open: boolean
  /** The selected tunes, in screen order. */
  entries: readonly CatalogEntry[]
  instruments: ReadonlySet<Instrument>
  /** True while the caller's write runs. */
  pending: boolean
  /** Hands the caller the patch; the caller writes it and closes the sheet. */
  onApply: (patch: BulkPatch) => void | Promise<unknown>
  /** The sheet closed without applying anything. */
  onCancel: () => void
}

export interface BulkEdit {
  /** Every field the sheet shows, in order. */
  fields: EditField[]
  /** The tuning fields among `fields`, each with its instrument, for a group per instrument. */
  tunings: { field: EditField; instrument: Instrument }[]
  /** The fields under Details: all but status, key, and the tunings. */
  details: Exclude<EditField, TuningKey>[]
  summaries: Record<EditField, Summary>
  /** The pick lists of the fields that offer one. */
  picks: Partial<Record<EditField, EditPick>>
  touched: Touched
  /** Undefined, or the value every tune already holds, leaves the field untouched. */
  touch: (field: EditField, value: TouchedValue | undefined) => void
  /**
   * Sets a names field to `names`. The edit is measured against the shared names shown when the
   * field was first edited: pass `shown`, the names its editor opened with, so a sync while the
   * editor is open never counts as the user's edit.
   */
  touchNames: (field: NamesField, names: string[], shown?: readonly string[]) => void
  /** Carries a rename made everywhere into every names field already edited. */
  renameNames: (from: string, to: string) => void
  /**
   * How many more names a names field holding `names`, edited from `shown`, can take before a
   * selected tune passes the API's limit.
   */
  namesRoom: (field: NamesField, names: readonly string[], shown?: readonly string[]) => number
  /** True when a selected tune still has a name of `field` once the edit is applied. */
  hasNamesLeft: (field: NamesField) => boolean
  touchedCount: number
  /** False until a field is touched, and while a write runs or the sheet is closing. */
  canSave: boolean
  save: () => void | Promise<unknown>
  /** Starts the sheet closing; `dismissed` reports it once the sheet is gone. */
  cancel: () => void
  /** True from Cancel until the sheet is presented again. */
  closing: boolean
  /** The sheet finished dismissing, by any route. */
  dismissed: () => void
}

/**
 * The tune form's own Details list over many tunes at once. Each row reads the value every
 * selected tune shares, Not set when they are all empty, or Mixed when they disagree; a names
 * row reads the shared names when there are any. Only a row the musician touches is written.
 */
export function useBulkEdit({
  open,
  entries,
  instruments,
  pending,
  onApply,
  onCancel,
}: BulkEditOptions): BulkEdit {
  const [touched, setTouched] = useState<Touched>({})
  const [closing, setClosing] = useState(false)
  const [session, setSession] = useState(0)
  // The session the sheet was presented for. Every way out ends here, including Escape, a
  // backdrop tap, a drag to the bottom, and the Android back button, which dismiss with the
  // backdrop role rather than through `closing`.
  const presentedFor = useRef<number | null>(null)
  // Two submits in one tick both read the same committed `pending`, so the guard is a ref.
  const applied = useRef(false)

  // Reset during render, not in an effect, so the sheet's first frame is already clean rather
  // than flashing the previous session's values.
  useResetOnChange(open, () => {
    if (open) {
      setTouched({})
      setClosing(false)
      setSession((current) => current + 1)
    }
  })

  // Lifted once the caller reports the write settled, so a failed edit can be tried again.
  useEffect(() => {
    if (!pending) applied.current = false
  })

  useEffect(() => {
    if (open) presentedFor.current = session
  }, [open, session])

  const summaries = useMemo(() => summarize(entries), [entries])
  const fields = useMemo(() => visibleEditFields(entries, instruments), [entries, instruments])

  const touch = (field: EditField, value: TouchedValue | undefined) => {
    setTouched((current) => {
      const next = { ...current }
      if (value === undefined || isUnchanged(summaries[field], value)) delete next[field]
      else next[field] = value
      return next
    })
  }

  // The shared names an edit of `field` is measured against: the base of its first edit, else
  // `shown`, the names its editor opened with, else those the tunes share now.
  const namesBase = useCallback(
    (field: NamesField, current: Touched, shown: readonly string[] | undefined): string[] => {
      const prior = current[field]
      const summary = summaries[field]
      if (isNamesEdit(prior)) return prior.base
      if (shown) return [...shown]
      return summary.kind === 'names' ? summary.names : []
    },
    [summaries],
  )

  // Stable while the selection and the touched fields hold, so a names editor reckons its room
  // once per edited list rather than on every render.
  const namesRoomFor = useCallback<BulkEdit['namesRoom']>(
    (field, names, shown) =>
      namesRoom(entries, field, { names: [...names], base: namesBase(field, touched, shown) }),
    [entries, namesBase, touched],
  )

  const touchNames: BulkEdit['touchNames'] = (field, names, shown) => {
    setTouched((current) => {
      const summary = summaries[field]
      const next = { ...current }
      const edit = { names, base: namesBase(field, current, shown) }
      if (isUnchanged(summary, edit)) delete next[field]
      else next[field] = edit
      return next
    })
  }

  const renameNames = (from: string, to: string) => {
    setTouched((current) => {
      const next = { ...current }
      for (const field of EDIT_FIELDS) {
        const edit = next[field]
        if (isNamesEdit(edit)) next[field] = renamedEdit(edit, from, to)
      }
      return next
    })
  }

  // Measured against the tunes as they read now, so a field that a sync or a rename everywhere
  // has made match neither enables Save nor writes.
  const effective = useMemo(
    () =>
      Object.fromEntries(
        Object.entries(touched).filter(
          ([field, value]) =>
            value !== undefined && !isUnchanged(summaries[field as EditField], value),
        ),
      ) as Touched,
    [touched, summaries],
  )
  const touchedCount = Object.keys(effective).length

  const save = () => {
    if (pending || closing || applied.current || touchedCount === 0) return
    applied.current = true
    return onApply(toPatch(effective))
  }

  const dismissed = () => {
    const presented = presentedFor.current
    presentedFor.current = null
    // A second report of one dismissal, one that ends after the caller closed the sheet, or one
    // that ends after a later session opened, belongs to a session that is already gone.
    if (presented === null || presented !== (open ? session : null)) return
    onCancel()
  }

  const tunings = fields.flatMap((field) => {
    const instrument = tuningInstrument(field)
    return instrument ? [{ field, instrument }] : []
  })
  const details = fields.filter(
    (field) => field !== 'status' && field !== 'key' && !isTuningKey(field),
  )

  return {
    fields,
    tunings,
    details,
    summaries,
    picks: PICKS,
    touched,
    touch,
    touchNames,
    renameNames,
    namesRoom: namesRoomFor,
    hasNamesLeft: (field) => {
      const edit = touched[field]
      return hasNamesLeft(entries, field, isNamesEdit(edit) ? edit : undefined)
    },
    touchedCount,
    canSave: !pending && !closing && touchedCount > 0,
    save,
    cancel: () => setClosing(true),
    closing,
    dismissed,
  }
}
