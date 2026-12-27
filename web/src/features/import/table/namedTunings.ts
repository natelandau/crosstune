import { TUNE_LIMITS, type Instrument } from '../../../api/vocabulary'
import { CAPO_FRETS, CAPO_INSTRUMENTS } from '../../../constants'
import { isTooLong } from '../list/characters'
import { instrumentsOfText } from './columnNames'
import { chooseInstrument, findFittingInstruments } from './instrumentChoice'

export interface NamedTuning {
  instrument: Instrument
  /** The tuning as written, or null when the part gives only a capo. */
  tuning: string | null
  capo: number | null
}

/** One part of a cell such as `Violin: AEAE; Guitar: DADGAD, capo 2`. */
export interface TuningPart {
  written: string
  /** What the part says, or null when it cannot be used. */
  named: NamedTuning | null
}

const CAPO_AT_END = /capo\s*(\d+)$/i
const ENDS_BEFORE_CAPO = /[\s,]$/

/** Cut a part at its first `:` into the instruments it can name and the rest. */
function cutPart(part: string): { instruments: readonly Instrument[]; rest: string } {
  const colon = part.indexOf(':')
  return colon < 0
    ? { instruments: [], rest: part }
    : { instruments: instrumentsOfText(part.slice(0, colon)), rest: part.slice(colon + 1).trim() }
}

function partsOf(text: string): string[] {
  return text
    .split(';')
    .map((part) => part.trim())
    .filter((part) => part !== '')
}

/** True when at least one part of the text says which instrument its tuning is for. */
export function namesInstruments(text: string): boolean {
  return text.includes(':') && partsOf(text).some((part) => cutPart(part).instruments.length > 0)
}

/** Take a capo off the end of a tuning. The rest is empty when there is nothing but the capo. */
function cutCapo(text: string): { tuning: string; capo: number | null } {
  const match = CAPO_AT_END.exec(text)
  const before = text.slice(0, match?.index)
  if (!match || (before !== '' && !ENDS_BEFORE_CAPO.test(before))) {
    return { tuning: text, capo: null }
  }
  return { tuning: before.trimEnd().replace(/,$/, '').trimEnd(), capo: Number(match[1]) }
}

function readPart(part: string, played: ReadonlySet<Instrument>): NamedTuning | null {
  const { instruments, rest } = cutPart(part)
  if (rest === '') return null
  const { tuning, capo } = cutCapo(rest)
  const instrument = chooseInstrument(findFittingInstruments([tuning], instruments), played)
  if (!instrument || isTooLong(tuning, TUNE_LIMITS.tuning)) return null
  const canHoldCapo = CAPO_INSTRUMENTS[instrument] && CAPO_FRETS.includes(String(capo))
  if (capo !== null && !canHoldCapo) return null
  return { instrument, tuning: tuning === '' ? null : tuning, capo }
}

/** Read the parts of a text for which `namesInstruments` is true. */
export function readNamedTunings(text: string, played: ReadonlySet<Instrument>): TuningPart[] {
  return partsOf(text).map((written) => ({ written, named: readPart(written, played) }))
}
