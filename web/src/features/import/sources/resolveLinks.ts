import { LINK_LIMITS } from '../../../api/vocabulary'
import type { LinkNames, SyncEngine } from '../../../sync/types'
import type { FoundTune } from '../foundTune'
import { IMPORT_LIMIT } from '../review/reviewModel'
import { cleanTrackTitle } from '../trackTitle'
import { waitFor } from './waitFor'

export type LookUpLinks = SyncEngine['resolveLinks']

/** Fewer than the API takes at once, so the progress moves and a lost set costs little. */
export const LINKS_PER_REQUEST = 10

// A longer wait costs the person more than the names are worth. The review opens without them.
const LONGEST_WAIT_SECONDS = 10

// A service that is down can hold each set until it times out.
const FAILED_SETS_IN_A_ROW = 2

/** How many of the links have been looked up. */
export interface LookupProgress {
  done: number
  total: number
}

/** What the services answered for each link of one import, with no names for a link they do not know. */
export type AnsweredLinks = Map<string, LinkNames>

/** True for a tune that a link can name. A title that the person cleared stays empty. */
const isUntitled = ({ title, hadTitle }: FoundTune) => title === '' && !hadTitle

/**
 * List each different link that has no title and no answer yet, of the untitled tunes that the
 * review shows. A link that is too long would refuse its whole set.
 */
export function linksToLookUp(
  tunes: readonly FoundTune[],
  answered: ReadonlyMap<string, LinkNames> = new Map(),
): string[] {
  const urls = tunes
    .slice(0, IMPORT_LIMIT)
    .filter(isUntitled)
    .flatMap(({ links }) => links.filter(({ title }) => title === null))
    .map(({ url }) => url)
  return [...new Set(urls)].filter((url) => url.length <= LINK_LIMITS.url && !answered.has(url))
}

/**
 * Look up the links of tunes with no title, add what the services answer to `answered`, and name
 * the tunes by it. A link that could not be looked up keeps no title and gets no answer. Aborting
 * `signal` ends the lookups early.
 */
export async function resolveLinks(
  tunes: readonly FoundTune[],
  lookUp: LookUpLinks,
  {
    signal,
    answered,
    onProgress,
  }: {
    signal: AbortSignal
    answered: AnsweredLinks
    onProgress: (progress: LookupProgress) => void
  },
): Promise<FoundTune[]> {
  await lookUpNames(linksToLookUp(tunes, answered), lookUp, answered, signal, onProgress)
  return nameByLinks(tunes, answered)
}

/**
 * Name each untitled tune by its first link that a service knows, and give the links their titles.
 */
export function nameByLinks(
  tunes: readonly FoundTune[],
  names: ReadonlyMap<string, LinkNames>,
): FoundTune[] {
  return tunes.map((tune) => {
    if (!isUntitled(tune)) return tune
    const found = tune.links.flatMap(({ url }) => names.get(url) ?? [])
    const named = found.find(({ title, track_title }) => textOf(track_title) ?? textOf(title))
    const title = cleanTrackTitle(textOf(named?.track_title) ?? textOf(named?.title) ?? '')
    return {
      ...tune,
      title,
      hadTitle: title !== '',
      performer: tune.performer ?? textOf(named?.performer),
      links: tune.links.map((link) => ({
        ...link,
        title: link.title ?? textOf(names.get(link.url)?.title),
      })),
    }
  })
}

/** The text of a name, or null when there is none. */
const textOf = (name: string | null | undefined): string | null => name?.trim() || null

async function lookUpNames(
  urls: readonly string[],
  lookUp: LookUpLinks,
  answered: AnsweredLinks,
  signal: AbortSignal,
  onProgress: (progress: LookupProgress) => void,
): Promise<void> {
  let failedInARow = 0
  let hasWaited = false
  let done = 0
  onProgress({ done, total: urls.length })
  while (done < urls.length && !signal.aborted) {
    const set = urls.slice(done, done + LINKS_PER_REQUEST)
    const outcome = await lookUp(set, signal)
    if (outcome.kind === 'offline') break
    if (outcome.kind === 'rate_limited') {
      const { waitSeconds } = outcome
      if (hasWaited || waitSeconds === null || waitSeconds > LONGEST_WAIT_SECONDS) break
      hasWaited = true
      await waitFor(waitSeconds * 1000, signal)
      continue
    }
    failedInARow = outcome.kind === 'failed' ? failedInARow + 1 : 0
    if (failedInARow === FAILED_SETS_IN_A_ROW) break
    if (outcome.kind === 'ok') {
      set.forEach((url, index) => {
        const link = outcome.links[index]
        if (link) answered.set(url, link)
      })
    }
    done += set.length
    onProgress({ done, total: urls.length })
  }
}
