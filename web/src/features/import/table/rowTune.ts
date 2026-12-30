import { LINK_LIMITS, TUNE_LIMITS, type Instrument } from '../../../api/vocabulary'
import { foldText } from '../../../text/fold'
import { tidyNames } from '../../../text/names'
import { foundTune, type FoundTune } from '../foundTune'
import { notImportedValue } from '../importCopy'
import { hasLetterOrNumber, isTooLong } from '../list/characters'
import { tuningOfInstrument } from '../list/tunings'
import { isEmptyCell, readCell, withoutExportQuote, type Cell } from './cells'
import { readDate, type DateOrder } from './dates'
import { namesInstruments, readNamedTunings, type NamedTuning } from './namedTunings'
import { instrumentOfTarget, targetLabel, type ColumnTarget } from './targets'
import { readKey, readModes, readStatus, readTimeSignature } from './values'

/** A column whose values go to the tunes. */
export interface ImportedColumn {
  index: number
  target: ColumnTarget
  /** How the column writes a date such as `5/1/2019`, or null when it does not show it. */
  dateOrder: DateOrder | null
}

const LINE_BREAK = /\r\n|\r|\n/g
const TITLE_BREAK = /;|\n| \/ /

/** Keep the values that a list can hold, and give the others back in their order. */
function keepWithinLimits(
  values: readonly string[],
  longest: number,
  most: number,
): { kept: string[]; unusable: string[] } {
  const kept: string[] = []
  const unusable: string[] = []
  for (const value of values) {
    const target = isTooLong(value, longest) || kept.length >= most ? unusable : kept
    target.push(value)
  }
  return { kept, unusable }
}

/** Split other titles, and drop each that folds the same as the title or an earlier one. */
function readAlternateTitles(cell: Cell, title: string): string[] {
  const seen = new Set([foldText(title)])
  return cell.lines
    .join('\n')
    .split(TITLE_BREAK)
    .map((part) => part.trim())
    .filter((part) => {
      const folded = foldText(part)
      if (!hasLetterOrNumber(part) || seen.has(folded)) return false
      seen.add(folded)
      return true
    })
}

/**
 * Read one row into a tune, or return null when no imported column has a value in it. A value
 * that cannot be used is noted whole in `notImported`, in the order of the columns.
 */
export function readRowTune(
  row: readonly string[],
  columns: readonly ImportedColumn[],
  { played, date1904 }: { played: ReadonlySet<Instrument>; date1904: boolean },
): FoundTune | null {
  const cells = columns.map(({ index, target }) =>
    readCell(row[index] ?? '', target === 'title' ? 'title' : 'other'),
  )
  if (cells.every(isEmptyCell)) return null
  const cellOf = (wanted: ColumnTarget) =>
    cells[columns.findIndex(({ target }) => target === wanted)]

  const tune = foundTune(cellOf('title')?.text ?? '', { source: row.join('\t').trim() })
  const modes = readModes(cellOf('modes')?.text ?? '')

  const readShortText = (
    field: 'genre' | 'tuneType' | 'partStructure',
    text: string,
    limit: number,
  ): string[] => {
    if (isTooLong(text, limit)) return [text]
    tune[field] = text
    return []
  }

  const readList = (
    field: 'alternateTitles' | 'composerNames' | 'learnedFromNames',
    values: readonly string[],
    longest: number,
    most: number,
  ): string[] => {
    const { kept, unusable } = keepWithinLimits(values, longest, most)
    tune[field] = kept
    return unusable
  }

  /** Keep the first tuning or capo of the row for an instrument, and say whether it was. */
  const keepTuning = ({ instrument, tuning, capo }: NamedTuning): boolean => {
    if (instrument in tune.tunings || instrument in tune.capos) return false
    if (tuning !== null) tune.tunings[instrument] = tuningOfInstrument(tuning, instrument) ?? tuning
    if (capo !== null) tune.capos[instrument] = capo
    return true
  }

  /** Read a tuning column, where `instrument` is the one it is for, if any. */
  const readTunings = (cell: Cell, instrument: Instrument | null): string[] => {
    const { text } = cell
    if (namesInstruments(cell)) {
      return readNamedTunings(cell, played).flatMap(({ written, named }) =>
        named && keepTuning(named) ? [] : written,
      )
    }
    const isKept =
      instrument !== null &&
      !isTooLong(text, TUNE_LIMITS.tuning) &&
      keepTuning({ instrument, tuning: text, capo: null })
    return isKept ? [] : [text]
  }

  /** Put the cell's text in the tune, and give back what the tune cannot hold. */
  const readText = (column: ImportedColumn, cell: Cell): string[] => {
    const { target, dateOrder } = column
    const { text } = cell
    const instrument = instrumentOfTarget(target)
    if (instrument || target === 'tunings') return readTunings(cell, instrument)

    switch (target) {
      case 'status':
        tune.status = readStatus(text)
        return tune.status ? [] : [text]
      case 'key': {
        const key = readKey(text)
        if (!key) return [text]
        tune.key = key.key
        if (key.modes.length === 0) return []
        if (!modes) tune.modes = key.modes
        return modes && modes.join() !== key.modes.join() ? [text] : []
      }
      case 'modes':
        if (modes) tune.modes = modes
        return modes ? [] : [text]
      case 'time_signature':
        tune.timeSignature = readTimeSignature(text)
        return tune.timeSignature ? [] : [text]
      case 'learned_on':
        tune.learnedOn = readDate(text, dateOrder, date1904)
        return tune.learnedOn ? [] : [text]
      case 'genre':
        return readShortText('genre', text, TUNE_LIMITS.genre)
      case 'tune_type':
        return readShortText('tuneType', text, TUNE_LIMITS.tune_type)
      case 'part_structure':
        return readShortText('partStructure', text, TUNE_LIMITS.part_structure)
      case 'alternate_titles':
        return readList(
          'alternateTitles',
          readAlternateTitles(cell, tune.title),
          TUNE_LIMITS.alternate_titles,
          TUNE_LIMITS.alternate_titles_count,
        )
      case 'composer_names':
        return readList(
          'composerNames',
          tidyNames(cell.lines),
          TUNE_LIMITS.composer_names,
          TUNE_LIMITS.composer_names_count,
        )
      case 'learned_from_names':
        return readList(
          'learnedFromNames',
          tidyNames(cell.lines),
          TUNE_LIMITS.learned_from_names,
          TUNE_LIMITS.learned_from_names_count,
        )
      case 'links':
        return [text]
      default:
        return []
    }
  }

  const titleUrls: string[] = []
  const otherUrls: string[] = []
  columns.forEach((column, position) => {
    const { target, index } = column
    const cell = cells[position]
    if (!cell || isEmptyCell(cell)) return
    const note = (value: string, label = targetLabel(target)) =>
      tune.notImported.push(notImportedValue(label, value))

    if (target === 'notes') {
      const notes = withoutExportQuote(row[index] ?? '')
        .replace(LINE_BREAK, '\n')
        .trim()
      if (isTooLong(notes, TUNE_LIMITS.notes)) note(notes.replaceAll('\n', ' '))
      else tune.notes = notes
      return
    }

    if (cell.text !== '') for (const value of readText(column, cell)) note(value)
    if (target !== 'title' && target !== 'links') {
      for (const url of cell.urls) note(url)
      return
    }
    for (const url of cell.urls) {
      if (isTooLong(url, LINK_LIMITS.url)) note(url, targetLabel('links'))
      else (target === 'title' ? titleUrls : otherUrls).push(url)
    }
  })

  const urls = new Set([...titleUrls, ...otherUrls])
  tune.links = Array.from(urls, (url) => ({ url, title: null }))
  return tune
}
