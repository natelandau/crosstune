import type { Instrument } from '../../../api/vocabulary'
import { tuningOfInstrument } from '../list/tunings'

/** The instruments, of those possible, that have every known tuning among the texts. */
export function findFittingInstruments(
  texts: readonly string[],
  possible: readonly Instrument[],
): Instrument[] {
  let fitting = [...possible]
  for (const text of new Set(texts)) {
    const having = possible.filter((instrument) => tuningOfInstrument(text, instrument) !== null)
    if (having.length > 0) fitting = fitting.filter((instrument) => having.includes(instrument))
  }
  return fitting
}

/** The one instrument that fits, of those the musician plays first, or null to ask. */
export function chooseInstrument(
  fitting: readonly Instrument[],
  played: ReadonlySet<Instrument>,
): Instrument | null {
  const playedAndFitting = fitting.filter((instrument) => played.has(instrument))
  const candidates = playedAndFitting.length > 0 ? playedAndFitting : fitting
  const [only] = candidates
  return candidates.length === 1 && only ? only : null
}
