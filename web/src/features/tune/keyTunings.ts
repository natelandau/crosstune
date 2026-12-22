import type { Instrument } from '../../api/vocabulary'
import { playedTuningParts, tuningPartText, type TuningPart } from '../../domain/instruments'
import type { RowKeyPill } from '../../ui/attributes/AttributeRowEditor'
import { KEY } from '../../ui/keyName'
import { keyPill, keyRowText } from './keyMode'

/** The key and tunings a recording's or link's row shows. */
export interface MediaKeyTuningsData {
  pill: RowKeyPill | null
  parts: TuningPart[]
  /** The same, as a screen reader should hear it in the row's name. */
  spoken: string
}

/**
 * What a row of the tune page says about a recording's or link's key and tunings, or null when it
 * has nothing to say. Only the tunings of `instruments` show, standard ones too.
 */
export function mediaKeyTunings(
  row: { key?: string | null; mode?: string | null; tunings?: unknown },
  instruments: ReadonlySet<Instrument>,
): MediaKeyTuningsData | null {
  const key = row.key?.trim()
  const pill = key ? keyPill(key, row.mode) : null
  const parts = playedTuningParts(row.tunings, instruments, { withStandard: true })
  if (!pill && parts.length === 0) return null
  const spokenPill = keyRowText(key, row.mode)?.spokenText
  const spoken = [spokenPill && `${KEY} ${spokenPill}`, ...parts.map(tuningPartText)]
    .filter(Boolean)
    .join(', ')
  return { pill, parts, spoken }
}
