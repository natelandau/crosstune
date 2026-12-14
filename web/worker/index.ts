import { apiOrigin, type OriginEnv } from './origin'

export interface Env extends OriginEnv {
  ASSETS: { fetch(request: Request): Promise<Response> }
  /** Shared with the API, which trusts the visitor IP header only alongside it. */
  PROXY_SECRET?: string
}

export type Upstream = (request: Request) => Promise<Response>

const COUNTRY_HEADER = 'x-crosstune-country'
// The API falls back to these for the caller's country.
// Every web request reaches the API from the Worker's address, so these name the visitor.
const VISITOR_IP_HEADER = 'x-crosstune-client-ip'
const PROXY_SECRET_HEADER = 'x-crosstune-proxy-secret'
const CLIENT_IP_HEADERS = ['x-forwarded-for', 'x-real-ip', VISITOR_IP_HEADER, PROXY_SECRET_HEADER]
const BODYLESS_METHODS = new Set(['GET', 'HEAD'])

/**
 * Proxy `/v1/*` to the API for this hostname and hand everything else to the
 * assets layer. `run_worker_first` in wrangler.jsonc keeps asset requests from
 * reaching here at all; the assets branch is the safety net.
 */
export async function handleRequest(
  request: Request & { cf?: { country?: string } },
  env: Env,
  upstream: Upstream = (req) => fetch(req),
): Promise<Response> {
  const url = new URL(request.url)
  if (!url.pathname.startsWith('/v1/')) return env.ASSETS.fetch(request)

  const target = new URL(url.pathname + url.search, await apiOrigin(url.hostname, env))
  const headers = new Headers(request.headers)
  // Clerk's session cookie belongs to the site origin, not the API.
  headers.delete('cookie')
  // Only the edge's values count: a client must not choose its own country or address.
  headers.delete(COUNTRY_HEADER)
  for (const header of CLIENT_IP_HEADERS) headers.delete(header)
  const visitorIp = request.headers.get('cf-connecting-ip')
  // Only the production API holds the secret. Preview URLs share this Worker's secrets but
  // proxy to the development API or a pull request's API, which must never receive it.
  const toProduction = target.origin === new URL(env.API_ORIGIN_PRODUCTION).origin
  if (env.PROXY_SECRET && visitorIp && toProduction) {
    headers.set(VISITOR_IP_HEADER, visitorIp)
    headers.set(PROXY_SECRET_HEADER, env.PROXY_SECRET)
  }
  const country = request.cf?.country
  if (country) headers.set(COUNTRY_HEADER, country)
  // A streamed body needs duplex on Node, and the Workers runtime accepts it.
  const init: RequestInit & { duplex: 'half' } = {
    method: request.method,
    headers,
    body: BODYLESS_METHODS.has(request.method) ? null : request.body,
    redirect: 'manual',
    duplex: 'half',
  }
  try {
    return await upstream(new Request(target, init))
  } catch {
    // Every /v1 response the client sees must be one shape, including one the Worker never sent upstream.
    return new Response(
      JSON.stringify({ status: 502, title: 'Bad Gateway', detail: 'The API did not answer.' }),
      {
        status: 502,
        headers: { 'content-type': 'application/problem+json', 'cache-control': 'no-store' },
      },
    )
  }
}

export default {
  fetch: (request: Request, env: Env): Promise<Response> => handleRequest(request, env),
}
