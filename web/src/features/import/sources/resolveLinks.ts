import { LINK_LIMITS } from '../../../api/vocabulary'
import type { LinkNames, SyncEngine } from '../../../sync/types'
import type { FoundTune } from '../foundTune'
import { IMPORT_LIMIT } from '../review/reviewModel'
import { cleanTrackTitle } from '../trackTitle'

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

/**
 * List each different link that has no title, of the tunes with no title that the review shows. A
 * link that is too long would refuse its whole set.
 */
export function linksToLookUp(tunes: readonly FoundTune[]): string[] {
  const urls = tunes
    .slice(0, IMPORT_LIMIT)
    .filter(({ title }) => title === '')
    .flatMap(({ links }) => links.filter(({ title }) => title === null))
    .map(({ url }) => url)
  return [...new Set(urls)].filter((url) => url.length <= LINK_LIMITS.url)
}

/**
 * Name each tune with no title by its first link that a service knows, and give the links their
 * titles. A link that could not be looked up keeps no title. Aborting `signal` ends the lookups
 * early.
 */
export async function resolveLinks(
  tunes: readonly FoundTune[],
  lookUp: LookUpLinks,
  { signal, onProgress }: { signal: AbortSignal; onProgress: (progress: LookupProgress) => void },
): Promise<FoundTune[]> {
  const names = await lookUpNames(linksToLookUp(tunes), lookUp, signal, onProgress)
  return tunes.map((tune) => {
    if (tune.title !== '') return tune
    const found = tune.links.flatMap(({ url }) => names.get(url) ?? [])
    const named = found.find(({ title, track_title }) => textOf(track_title) ?? textOf(title))
    return {
      ...tune,
      title: cleanTrackTitle(textOf(named?.track_title) ?? textOf(named?.title) ?? ''),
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
  signal: AbortSignal,
  onProgress: (progress: LookupProgress) => void,
): Promise<Map<string, LinkNames>> {
  const names = new Map<string, LinkNames>()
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
        if (link) names.set(url, link)
      })
    }
    done += set.length
    onProgress({ done, total: urls.length })
  }
  return names
}

/** Resolves after `ms`, or at once when the signal aborts. */
function waitFor(ms: number, signal: AbortSignal): Promise<void> {
  return new Promise((resolve) => {
    if (signal.aborted) {
      resolve()
      return
    }
    const end = () => {
      clearTimeout(timer)
      signal.removeEventListener('abort', end)
      resolve()
    }
    const timer = setTimeout(end, ms)
    signal.addEventListener('abort', end)
  })
}
