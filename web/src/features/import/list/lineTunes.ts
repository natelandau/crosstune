import { appendAll } from './appendAll'
import { hasLetterOrNumber, isWordCharacter } from './characters'
import { readEndings, type TitleWithEndings } from './endings'
import type { LineCharacter, LineLink } from './lineCharacters'
import { cutIntoPieces } from './linePieces'
import { withoutAddresses } from './listLine'
import { splitMedley } from './medley'

export interface LineTune extends TitleWithEndings {
  urls: string[]
}

/** The links in the text, in order. A Markdown link comes before an address in its own text. */
function linksIn(characters: readonly LineCharacter[]): LineLink[] {
  const links = new Set<LineLink>()
  for (const { address, markdownLink } of characters) {
    if (markdownLink) links.add(markdownLink)
    if (address) links.add(address)
  }
  return [...links]
}

/** The one bare address that every tune of the piece shares, or null. */
function sharedAddress(
  piece: readonly LineCharacter[],
  links: readonly LineLink[],
): LineLink | null {
  const [link] = links
  const index = piece.findIndex(({ address }) => address !== null)
  if (!link || links.length > 1 || index < 0) return null
  const isWord = ({ character }: LineCharacter) => isWordCharacter(character)
  const isBetweenWords = piece.slice(0, index).some(isWord) && piece.slice(index + 1).some(isWord)
  return isBetweenWords ? null : link
}

function readPiece(piece: readonly LineCharacter[]): LineTune[] {
  const links = linksIn(piece)
  const shared = sharedAddress(piece, links)

  const tunes: { title: string; links: Set<LineLink> }[] = []
  let addressesBeforeFirstTune: LineLink[] = []
  for (const part of splitMedley(piece)) {
    const title = withoutAddresses(part)
    const ownLinks = linksIn(part)
    if (hasLetterOrNumber(title)) {
      tunes.push({ title, links: new Set([...addressesBeforeFirstTune, ...ownLinks]) })
      addressesBeforeFirstTune = []
      continue
    }
    // A Markdown link belongs only to a part with its text, so only bare addresses move.
    const addresses = part.flatMap(({ address }) => address ?? [])
    const tuneBefore = tunes.at(-1)
    if (tuneBefore) for (const address of addresses) tuneBefore.links.add(address)
    else appendAll(addressesBeforeFirstTune, addresses)
  }

  if (tunes.length === 0) {
    const urls = new Set(links.map(({ url }) => url))
    return Array.from(urls, (url) => ({
      title: '',
      key: null,
      modes: [],
      tuning: null,
      urls: [url],
    }))
  }

  const places = new Map(links.map((link, place) => [link, place]))
  const placeOf = (link: LineLink) => places.get(link) ?? 0
  return tunes.map((tune) => {
    if (shared) tune.links.add(shared)
    const inOrder = [...tune.links].sort((a, b) => placeOf(a) - placeOf(b))
    return { ...readEndings(tune.title), urls: unique(inOrder.map(({ url }) => url)) }
  })
}

const unique = (urls: readonly string[]) => [...new Set(urls)]

function agree(a: LineTune, b: LineTune): boolean {
  const isSameOrMissing = (left: string | null, right: string | null) =>
    left === null || right === null || left === right
  return (
    isSameOrMissing(a.key, b.key) &&
    isSameOrMissing(a.tuning, b.tuning) &&
    isSameOrMissing(a.modes[0] ?? null, b.modes[0] ?? null)
  )
}

/** The first of `places`, before the place `limit`, that holds the same tune. */
function findMatch(
  tunes: readonly LineTune[],
  places: readonly number[],
  limit: number,
  tune: LineTune,
): LineTune | undefined {
  for (const place of places) {
    if (place >= limit) return undefined
    const earlier = tunes[place]
    if (earlier && agree(earlier, tune)) return earlier
  }
  return undefined
}

/** Read the tunes on a line that is not a heading. */
export function readLineTunes(line: readonly LineCharacter[]): LineTune[] {
  const tunes: LineTune[] = []
  // Where each title is in `tunes`, in order.
  const placesByTitle = new Map<string, number[]>()
  for (const piece of cutIntoPieces(line)) {
    // A medley that plays one tune twice keeps both, so only earlier pieces are searched.
    const earlierTunes = tunes.length
    for (const tune of readPiece(piece)) {
      const places = placesByTitle.get(tune.title) ?? []
      const match = tune.title === '' ? undefined : findMatch(tunes, places, earlierTunes, tune)
      if (match) {
        match.key ??= tune.key
        match.tuning ??= tune.tuning
        if (match.modes.length === 0) match.modes = tune.modes
        appendAll(match.urls, tune.urls)
        continue
      }
      places.push(tunes.length)
      placesByTitle.set(tune.title, places)
      tunes.push(tune)
    }
  }
  return tunes.map((tune) => ({ ...tune, urls: unique(tune.urls) }))
}
