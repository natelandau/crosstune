import type { Provider } from '../../api/vocabulary'
import { SLIPPERY_HILL_FILES, SLIPPERY_HILL_ORIGIN } from './detect'

const TRACKING_PARAMS: ReadonlySet<string> = new Set([
  'utm_source',
  'utm_medium',
  'utm_campaign',
  'utm_term',
  'utm_content',
  'si',
  'feature',
])

const SLIPPERY_HILL_PAGE = /^\/content\/([A-Za-z0-9-]+)\/?$/
const LEADING_CONTROLS_AND_SPACES = /^[\0-\x20]+/
// Without half surrogates, which encodeURIComponent refuses.
const BEYOND_ASCII = /[\u0080-\ud7ff\ue000-\u{10ffff}]+/gu
const SCHEME = /^([a-z][a-z0-9+.-]*):/i
const SCHEMES_WITH_PARAMS = /^(?:https?)?$/i

interface UrlParts {
  /** In lowercase, or empty when the text has none. */
  scheme: string
  /** The host with its port and user name, as written. */
  authority: string
  path: string
  /** The text after the first ";" in the last segment of the path. */
  params: string
  query: string
}

function isBracketedHost(host: string): boolean {
  if (/^v/i.test(host)) return /^v[0-9a-f]+\../i.test(host)
  const [address, zone, ...rest] = host.split('%')
  return zone !== '' && rest.length === 0 && URL.canParse(`http://[${address}]/`)
}

/** Whether the API's parser takes the authority, by its rules for brackets and lookalikes. */
function isValidAuthority(authority: string): boolean {
  if (/[[\]]/.test(authority)) {
    const [, host] = /^\[([^\]]*)\](?::.*)?$/.exec(authority.replace(/^.*@/, '')) ?? []
    if (host === undefined || !isBracketedHost(host)) return false
  }
  // A character such as U+2100 becomes "a/c" when the host is normalized, which moves its end.
  const text = authority.replace(/[@:#?]/g, '')
  const normalized = text.normalize('NFKC')
  return normalized === text || !/[/?#@:]/.test(normalized)
}

/**
 * Split an address as the API's parser does, or return null for one it refuses. `URL` is no
 * substitute: it rewrites hosts, ports, and paths that the API stores as written.
 */
function splitUrl(url: string): UrlParts | null {
  let rest = url.replace(LEADING_CONTROLS_AND_SPACES, '').replace(/[\t\r\n]/g, '')
  const scheme = SCHEME.exec(rest)?.[1] ?? ''
  if (scheme !== '') rest = rest.slice(scheme.length + 1)

  const authority = /^\/\/([^/?#]*)/.exec(rest)?.[1]
  if (authority !== undefined) {
    if (!isValidAuthority(authority)) return null
    rest = rest.slice(authority.length + 2)
  }

  const [beforeFragment = ''] = rest.split('#', 1)
  const queryStart = beforeFragment.indexOf('?')
  const wholePath = queryStart < 0 ? beforeFragment : beforeFragment.slice(0, queryStart)
  const paramsStart = SCHEMES_WITH_PARAMS.test(scheme)
    ? wholePath.indexOf(';', wholePath.lastIndexOf('/') + 1)
    : -1
  return {
    scheme: scheme.toLowerCase(),
    authority: authority ?? '',
    path: paramsStart < 0 ? wholePath : wholePath.slice(0, paramsStart),
    params: paramsStart < 0 ? '' : wholePath.slice(paramsStart + 1),
    query: queryStart < 0 ? '' : beforeFragment.slice(queryStart + 1),
  }
}

/** The query without tracking parameters, and with only the first value of each name. */
function cleanQuery(query: string): string {
  const kept = new Map<string, string>()
  // Node decodes a character beside an escape that is not UTF-8 wrongly, so all are escaped.
  const escaped = query.replace(BEYOND_ASCII, (text) => encodeURIComponent(text))
  // The constructor drops one "?" from the start, so a "?" of the query's own needs another.
  for (const [name, value] of new URLSearchParams(`?${escaped}`)) {
    if (!TRACKING_PARAMS.has(name) && !kept.has(name)) kept.set(name, value)
  }
  // The API escapes "*" and keeps "~", the reverse of what URLSearchParams does.
  return new URLSearchParams([...kept]).toString().replaceAll('*', '%2A').replaceAll('%7E', '~')
}

/**
 * Clean a web address as the API does before it stores a link, so an address that is not saved
 * yet can be compared with a stored one. YouTube, TIDAL, Internet Archive, and Slippery-Hill
 * give one address for each recording. Any other address loses its tracking parameters and its
 * fragment, and `http` becomes `https`. An address the API cannot parse stays as pasted.
 * `fixtures/link-detection` pins the result for every client.
 */
export function normalizeUrl(url: string, provider: Provider, providerRef: string | null): string {
  if (providerRef) {
    if (provider === 'youtube') return `https://www.youtube.com/watch?v=${providerRef}`
    if (provider === 'tidal') return `https://tidal.com/${providerRef.replace(':', '/')}`
    if (provider === 'internet_archive') return `https://archive.org/details/${providerRef}`
    if (provider === 'slippery_hill') {
      return `${SLIPPERY_HILL_ORIGIN}${SLIPPERY_HILL_FILES}${providerRef}`
    }
  }
  const parts = splitUrl(url)
  if (!parts) return url
  if (provider === 'slippery_hill') {
    const page = SLIPPERY_HILL_PAGE.exec(parts.path)?.[1]
    if (page !== undefined) return `${SLIPPERY_HILL_ORIGIN}/content/${page}`
  }

  const scheme = parts.scheme === 'http' ? 'https' : parts.scheme
  const path = parts.params === '' ? parts.path : `${parts.path};${parts.params}`
  const query = cleanQuery(parts.query)
  // An address with an empty host keeps its slashes, as in "https:///a".
  const hasSlashes =
    parts.authority !== '' ||
    path.startsWith('//') ||
    (scheme === 'https' && (path === '' || path.startsWith('/')))
  return [
    scheme === '' ? '' : `${scheme}:`,
    hasSlashes ? `//${parts.authority}` : '',
    path,
    query === '' ? '' : `?${query}`,
  ].join('')
}
