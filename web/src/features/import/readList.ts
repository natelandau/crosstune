import { foundTune, type FoundTune } from './foundTune'
import { addHeading, readHeading, type Heading } from './list/headings'
import { readLineTunes } from './list/lineTunes'
import { listLines, readListLine } from './list/listLine'
import { refuseLongText } from './readLimits'

export interface ListRead {
  tunes: FoundTune[]
  /** The lines that are not blank, headings included. */
  lineCount: number
}

/**
 * Read a pasted or opened list into tunes, with the keys, tunings, statuses, and links that it
 * gives. No title is corrected. `fixtures/import/README.md` holds the rules for every client.
 *
 * @throws ImportReadError when a line is too long.
 */
export function readList(text: string): ListRead {
  const lines = listLines(text)
  for (const line of lines) refuseLongText(line, 'text')
  const tunes: FoundTune[] = []
  let headings: Heading[] = []

  for (const source of lines) {
    const line = readListLine(source)
    const heading = readHeading(line.text)
    if (heading) {
      headings = addHeading(headings, heading)
      continue
    }

    const headingKey = headings.findLast(({ key }) => key !== null)?.key
    const status = headings.findLast((other) => other.status !== null)?.status ?? null
    for (const { title, key, modes, tuning, urls } of readLineTunes(line.characters)) {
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

  return { tunes, lineCount: lines.length }
}
