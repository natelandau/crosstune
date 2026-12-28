import { LINK_LIMITS } from '../../../api/vocabulary'
import type { SyncEngine } from '../../../sync/types'
import type { FoundTune } from '../foundTune'
import { cleanTrackTitle } from '../trackTitle'

export type LookUpLinks = SyncEngine['resolveLinks']

/** Fewer than the API takes at once, so the progress moves and a lost set costs little. */
export const LINKS_PER_REQUEST = 10

// A longer wait costs the person more than the titles are worth. The review opens without them.
const LONGEST_WAIT_SECONDS = 10

// A service that is down can hold each set until it times out.
const FAILED_SETS_IN_A_ROW = 2

/** How many of the links have been looked up. */
export interface LookupProgress {
  done: number
  total: number
}

/**
 * List each different link that has no title, those of tunes with no title first, because a
 * limit can end the lookups early. A link that is too long would refuse its whole set.
 */
export function linksToLookUp(tunes: readonly FoundTune[]): string[] {
  const urls = tunes
    .toSorted((a, b) => Number(a.title !== '') - Number(b.title !== ''))
    .flatMap(({ links }) => links.filter(({ title }) => title === null))
    .map(({ url }) => url)
  return [...new Set(urls)].filter((url) => url.length <= LINK_LIMITS.url)
}

/**
 * Give each link the title that its service has, and that title to a tune with none. A link that
 * could not be looked up keeps no title. Aborting `signal` ends the lookups early.
 */
export async function resolveLinks(
  tunes: readonly FoundTune[],
  lookUp: LookUpLinks,
  { signal, onProgress }: { signal: AbortSignal; onProgress: (progress: LookupProgress) => void },
): Promise<FoundTune[]> {
  const titles = await lookUpTitles(linksToLookUp(tunes), lookUp, signal, onProgress)
  return tunes.map((tune) => {
    const links = tune.links.map((link) => ({
      ...link,
      title: link.title ?? titles.get(link.url) ?? null,
    }))
    const found = links.find(({ title }) => title !== null)?.title ?? ''
    return { ...tune, links, title: tune.title || cleanTrackTitle(found) }
  })
}

async function lookUpTitles(
  urls: readonly string[],
  lookUp: LookUpLinks,
  signal: AbortSignal,
  onProgress: (progress: LookupProgress) => void,
): Promise<Map<string, string>> {
  const titles = new Map<string, string>()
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
        const title = outcome.titles[index]?.trim()
        if (title) titles.set(url, title)
      })
    }
    done += set.length
    onProgress({ done, total: urls.length })
  }
  return titles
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
