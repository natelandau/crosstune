import { foundTune, type FoundTune } from './foundTune'
import { addHeading, readHeading, type Heading } from './list/headings'
import { readLineTunes } from './list/lineTunes'
import { eachListLine, readListLine } from './list/listLine'
import { ListCounter, refuseLongText } from './readLimits'

export interface ListRead {
  tunes: FoundTune[]
  /** The lines that are not blank, headings included. */
  lineCount: number
}

/**
 * Read a pasted or opened list into tunes, with the keys, tunings, statuses, and links that it
 * gives. No title is corrected. `fixtures/import/README.md` holds the rules for every client.
 *
 * Pass one `counter` for the parts of one list.
 *
 * @throws ImportReadError when a line is too long, or the list has too many lines or tunes.
 */
export function readList(text: string, counter = new ListCounter()): ListRead {
  let lineCount = 0
  const tunes: FoundTune[] = []
  let headings: Heading[] = []

  for (const source of eachListLine(text)) {
    lineCount += 1
    counter.addLines(1)
    refuseLongText(source, 'text')
    const line = readListLine(source)
    const heading = readHeading(line.text)
    if (heading) {
      headings = addHeading(headings, heading)
      continue
    }

    const headingKey = headings.findLast(({ key }) => key !== null)?.key
    const status = headings.findLast((other) => other.status !== null)?.status ?? null
    const lineTunes = readLineTunes(line.characters)
    counter.addTunes(lineTunes.length)
    for (const { title, key, modes, tuning, urls } of lineTunes) {
      const fromHeading = key === null ? headingKey : undefined
      tunes.push(
        foundTune(title, {
          key: fromHeading?.key ?? key,
          modes: [...(fromHeading?.modes ?? modes)],
          looseTuning: tuning,
          status,
          links: urls.map((url) => ({ url, title: null })),
          source,
        }),
      )
    }
  }

  return { tunes, lineCount }
}
