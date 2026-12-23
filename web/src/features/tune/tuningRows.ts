import { INSTRUMENTS, type Instrument } from '../../api/vocabulary'
import {
  capoLabel,
  isTuningKey,
  tuningEntry,
  tuningInstruments,
  tuningKey,
  tuningKeyInstrument,
  tuningLabel,
  type TuningKey,
} from '../../domain/instruments'
import type { RowButtonLookup } from '../../ui/attributes/useAddDetailFocus'

/** An instrument's capo, which Details shows as a row of its own. */
export type CapoKey = `capo:${Instrument}`

/** A Details row of an instrument's tuning or capo. */
export type TuningRowId = TuningKey | CapoKey

const capoKey = (instrument: Instrument): CapoKey => `capo:${instrument}`

const ROW_INSTRUMENTS = new Map<string, Instrument>(
  INSTRUMENTS.flatMap((instrument) => [
    [tuningKey(instrument), instrument],
    [capoKey(instrument), instrument],
  ]),
)

export const isTuningRowId = (id: string): id is TuningRowId => ROW_INSTRUMENTS.has(id)

/** The instrument whose tuning menu a row opens. */
export const tuningRowInstrument = (id: TuningRowId): Instrument => ROW_INSTRUMENTS.get(id)!

/**
 * A Details row for every set tuning and capo, each capo after its tuning.
 * @param played The instruments the musician plays, which decide what a banjo is called.
 * @param showsUnset Also gives an unset tuning a row, with null text, for each instrument played or
 *   holding a capo.
 */
export function tuningDetailRows(
  tunings: unknown,
  played: ReadonlySet<Instrument>,
  { showsUnset = false }: { showsUnset?: boolean } = {},
): { id: TuningRowId; label: string; text: string | null }[] {
  return INSTRUMENTS.flatMap((instrument) => {
    const { tuning, capo } = tuningEntry(tunings, instrument)
    return [
      ...(tuning || (showsUnset && (played.has(instrument) || capo !== null))
        ? [
            {
              id: tuningKey(instrument),
              label: tuningLabel(instrument, played),
              text: tuning || null,
            },
          ]
        : []),
      ...(capo === null
        ? []
        : [{ id: capoKey(instrument), label: capoLabel(instrument, played), text: String(capo) }]),
    ]
  })
}

/**
 * The tunings Add Detail… offers: each one not set, of `instruments` and of any other instrument
 * that holds only a capo.
 */
export function addableTunings(
  tunings: unknown,
  instruments: ReadonlySet<Instrument>,
): TuningKey[] {
  return tuningInstruments(instruments, { tunings })
    .filter((instrument) => tuningEntry(tunings, instrument).tuning === null)
    .map(tuningKey)
}

/**
 * The row to focus for a detail added from Add Detail…: its own, or the capo's for a tuning
 * editor that saved only a capo.
 */
export function addedDetailRow(id: string, rowButton: RowButtonLookup) {
  const instrument = isTuningKey(id) ? tuningKeyInstrument(id) : undefined
  return rowButton(id) ?? (instrument ? rowButton(capoKey(instrument)) : undefined)
}
