import { LINK_LIMITS } from '../../../api/vocabulary'
import { detectProvider } from '../../links/detect'
import { normalizeUrl } from '../../links/normalizeUrl'
import type { FoundTune } from '../foundTune'
import { notImportedValue } from '../importCopy'
import { isTooLong } from '../list/characters'
import { targetLabel } from '../table/targets'

/** Whether the API refuses the link as it is stored. Escaped characters can make it longer there. */
function isRefused(url: string): boolean {
  const { provider, provider_ref } = detectProvider(url)
  return isTooLong(normalizeUrl(url.trim(), provider, provider_ref), LINK_LIMITS.url)
}

/**
 * Move each link that the API would refuse to what was not imported, so the person sees it. A sync
 * drops a refused link and says nothing.
 */
export function withoutRefusedLinks(tune: FoundTune): FoundTune {
  const refused = tune.links.filter(({ url }) => isRefused(url))
  if (refused.length === 0) return tune
  return {
    ...tune,
    links: tune.links.filter((link) => !refused.includes(link)),
    notImported: [
      ...tune.notImported,
      ...refused.map(({ url }) => notImportedValue(targetLabel('links'), url)),
    ],
  }
}
