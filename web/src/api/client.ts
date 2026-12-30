import createClient, { type Middleware } from 'openapi-fetch'
import type { paths } from './schema'
import type { Problem, SyncApi } from './types'

/** A non-2xx API answer. `problem` is null when the body is not a Problem document, such as a gateway's error page; branch on `problemType`, never on the message. */
export class ApiError extends Error {
  override readonly name = 'ApiError'
  readonly problemType: string | null
  constructor(
    readonly status: number,
    readonly problem: Problem | null,
    /** Whole seconds from a `Retry-After` header, or null when absent or not a number of seconds. */
    readonly retryAfterSeconds: number | null = null,
    /** The API's Sentry trace for this request, from `X-Trace-ID`, so a report of this error links to the API's. */
    readonly traceId: string | null = null,
  ) {
    super(problem?.detail ?? `API request failed with status ${status}`)
    this.problemType = problem?.type ?? null
  }
}

/** No session token, so the request was never sent. Unlike a 401, the server has not refused anything. */
export class NoTokenError extends Error {
  override readonly name = 'NoTokenError'
  constructor() {
    super('No session token available')
  }
}

/** The request never reached the server: no connection, DNS failure, or a blocked origin. */
export class NetworkError extends Error {
  override readonly name = 'NetworkError'
  constructor(cause: unknown) {
    super('Network request failed', { cause })
  }
}

/** A presigned object PUT or GET failed. It carries no problem body: the signature, not the API, is its contract. */
export class TransferError extends Error {
  override readonly name = 'TransferError'
  constructor(readonly status: number) {
    super(`Object transfer failed with status ${status}`)
  }
}

// Names the API's Sentry trace for the request on every response.
const TRACE_ID_HEADER = 'X-Trace-ID'

// The one call made before anyone is signed in, so it carries no token.
const REGION_PATH = '/v1/region'

const PUT_BASE_TIMEOUT_MS = 60_000
// About 128 kbps, the slowest link that still finishes a maximum-size file and its
// confirmation inside the API's one-hour upload slot.
const PUT_BYTES_PER_MS = 16
const GET_TIMEOUT_MS = 120_000
const API_TIMEOUT_MS = 60_000
// Past the API's own limit of 120 s for the model, so its answer always wins.
const AI_READ_TIMEOUT_MS = 130_000

/** Waits between attempts after a 502 or 504, about 15 s in all: enough for a sleeping API to wake. */
export const GATEWAY_RETRY_DELAYS_MS: readonly number[] = [500, 1000, 2000, 4000, 8000]
// 503 is left out on purpose: the API sends it when a feature is not configured, which a retry cannot fix.
const GATEWAY_STATUSES: ReadonlySet<number> = new Set([502, 504])

export interface ApiClientOptions {
  baseUrl: string
  getToken: () => Promise<string | null>
  /** The account this client acts for, or null for one that never holds a token. A token whose
   * subject is any other user is never sent. */
  userId: string | null
  clientVersion: string
  fetch?: (request: Request) => Promise<Response>
  /** Override the PUT timeout formula (bytes in, ms out). Tests only. */
  putTimeoutMs?: (bytes: number) => number
  /** Override the fixed GET timeout in ms. Tests only. */
  getTimeoutMs?: number
  /** Override the per-attempt API timeout in ms. Tests only. */
  apiTimeoutMs?: number
  /** Override the waits between gateway retries in ms. Tests only. */
  gatewayRetryDelaysMs?: readonly number[]
  /** Called when a response says its request created the account. */
  onAccountCreated?: () => void
}

/** The `sub` claim of a JWT, or null when the token is not one. Unverified: only the server trusts it. */
export function tokenSubject(token: string): string | null {
  const payload = token.split('.')[1]
  if (!payload) return null
  try {
    const base64 = payload.replace(/-/g, '+').replace(/_/g, '/')
    const claims: unknown = JSON.parse(atob(base64.padEnd(Math.ceil(base64.length / 4) * 4, '=')))
    const sub = (claims as { sub?: unknown } | null)?.sub
    return typeof sub === 'string' ? sub : null
  } catch {
    return null
  }
}

export function createApiClient(options: ApiClientOptions): SyncApi {
  const baseFetch = options.fetch ?? ((input: Request) => globalThis.fetch(input))
  const putTimeoutMs =
    options.putTimeoutMs ??
    ((bytes: number) => Math.ceil(PUT_BASE_TIMEOUT_MS + bytes / PUT_BYTES_PER_MS))
  const getTimeoutMs = options.getTimeoutMs ?? GET_TIMEOUT_MS
  const apiTimeoutMs = options.apiTimeoutMs ?? API_TIMEOUT_MS
  const gatewayRetryDelaysMs = options.gatewayRetryDelaysMs ?? GATEWAY_RETRY_DELAYS_MS
  const auth: Middleware = {
    async onRequest({ request }) {
      if (new URL(request.url).pathname === REGION_PATH) return request
      const token = await options.getToken()
      if (!token) throw new NoTokenError()
      // The token source follows whoever is signed in now, which can be another account
      // than the one whose database this client syncs.
      if (tokenSubject(token) !== options.userId) {
        throw new NoTokenError()
      }
      request.headers.set('Authorization', `Bearer ${token}`)
      request.headers.set('X-Client-Version', options.clientVersion)
      request.headers.set('X-Client-Platform', 'web')
      return request
    },
  }

  // The timeout signal also bounds the body read that follows, and the caller's own signal still
  // stops it.
  const sendWithin = (request: Request, timeoutMs: number): Promise<Response> =>
    baseFetch(
      new Request(request, {
        signal: AbortSignal.any([AbortSignal.timeout(timeoutMs), request.signal]),
      }),
    )
  const sendOnce = (request: Request) => sendWithin(request, apiTimeoutMs)

  // fetch consumes a request's body, so each attempt but the last sends a clone to keep the
  // body intact for a resend.
  async function withGatewayRetries(input: Request): Promise<Response> {
    for (const delayMs of gatewayRetryDelaysMs) {
      const response = await sendOnce(input.clone())
      if (!GATEWAY_STATUSES.has(response.status)) return response
      discardBody(response)
      await wait(delayMs, input.signal)
    }
    return sendOnce(input)
  }

  const client = createClient<paths>({
    // Unless a build supplies an origin, the client calls /v1 on its own: the
    // Vite proxy locally, the Worker when hosted. A browser resolves an empty
    // baseUrl against the page location on its own, but the fetch client needs
    // an absolute URL, so mirror that resolution.
    baseUrl: options.baseUrl || globalThis.location?.origin || '',
    fetch: withGatewayRetries,
  })
  const accountSignals: Middleware = {
    onResponse({ response }) {
      const kind = response.headers.get('X-Account-Created')
      if (kind !== 'free' && kind !== 'comp') return
      try {
        options.onAccountCreated?.()
      } catch (error) {
        // A callback must never fail the request that carried it.
        console.warn('API client callback onAccountCreated threw; expected it to return', error)
      }
    },
  }
  client.use(auth)
  client.use(accountSignals)

  // Presigned URLs carry their own credential in the signature, so these bypass
  // openapi-fetch entirely and never receive the bearer token.
  async function transfer(request: Request): Promise<Response> {
    const response = await withNetworkErrors(() => baseFetch(request))
    if (response.ok) return response
    discardBody(response)
    throw new TransferError(response.status)
  }

  const byRecording = (recordingId: string) => ({
    params: { path: { recording_id: recordingId } },
  })

  const byScan = (scanId: string) => ({ params: { path: { scan_id: scanId } } })

  return {
    async push(changes) {
      return unwrap(client.POST('/v1/sync/push', { body: { changes } }))
    },
    async pull(since) {
      return unwrap(client.GET('/v1/sync/pull', { params: { query: { since } } }))
    },
    async events(since) {
      return unwrap(client.GET('/v1/sync/events', { params: { query: { since } } }))
    },
    async resolveLink(url) {
      return unwrap(client.POST('/v1/links/resolve', { body: { url } }))
    },
    async resolveLinks(urls, signal) {
      return unwrap(
        client.POST('/v1/links/resolve-batch', { body: { urls }, signal, fetch: sendOnce }),
      )
    },
    async readTunes(request, signal) {
      return unwrap(
        client.POST('/v1/import/read', {
          body: request,
          signal,
          fetch: (input) => sendWithin(input, AI_READ_TIMEOUT_MS),
        }),
      )
    },
    async readPlaylist(url, position, signal) {
      return unwrap(
        client.POST('/v1/import/playlist', { body: { url, position }, signal, fetch: sendOnce }),
      )
    },
    async readAllowance() {
      return unwrap(client.GET('/v1/import/allowance'))
    },
    async searchRecordings(q, providers, country) {
      return unwrap(client.POST('/v1/links/search', { body: { q, providers, country } }))
    },
    async searchPlaces(q, near) {
      return unwrap(client.GET('/v1/places/search', { params: { query: { q, ...near } } }))
    },
    async reversePlace(lat, lon) {
      const result = await withNetworkErrors(() =>
        client.GET('/v1/places/reverse', { params: { query: { lat, lon } } }),
      )
      if (result.data !== undefined) return result.data
      if (result.response.status === 404) return null
      throw apiError(result)
    },
    async mapKitToken() {
      return unwrap(
        client.GET('/v1/places/mapkit-token', {
          params: { query: { origin: window.location.origin } },
        }),
      )
    },
    async placeSnapshot(query) {
      return unwrap(client.GET('/v1/places/snapshot', { params: { query } }))
    },
    async me() {
      return unwrap(client.GET('/v1/me'))
    },
    async region() {
      return unwrap(client.GET(REGION_PATH))
    },
    async accountStatus() {
      return unwrap(client.POST('/v1/account-status'))
    },
    async deleteAccount({ appleAuthorizationCode } = {}) {
      return unwrapEmpty(
        appleAuthorizationCode
          ? client.DELETE('/v1/me', {
              body: { apple_authorization_code: appleAuthorizationCode, apple_client: 'web' },
            })
          : client.DELETE('/v1/me'),
      )
    },
    async refreshBilling() {
      return unwrapEmpty(client.POST('/v1/me/billing/refresh'))
    },
    async withdraw() {
      return unwrapEmpty(client.POST('/v1/me/billing/withdraw'))
    },
    async requestUploadSlot(recordingId, body) {
      return unwrap(
        client.POST('/v1/recordings/{recording_id}/upload-slot', {
          ...byRecording(recordingId),
          body,
        }),
      )
    },
    async uploadFinished(recordingId) {
      return unwrapEmpty(
        client.POST('/v1/recordings/{recording_id}/uploaded', byRecording(recordingId)),
      )
    },
    async retryRecording(recordingId) {
      return unwrapEmpty(
        client.POST('/v1/recordings/{recording_id}/retry', byRecording(recordingId)),
      )
    },
    async downloadUrl(recordingId, signal) {
      return unwrap(
        client.GET('/v1/recordings/{recording_id}/download', {
          ...byRecording(recordingId),
          signal,
        }),
      )
    },
    async peaksUrl(recordingId) {
      return unwrap(client.GET('/v1/recordings/{recording_id}/peaks', byRecording(recordingId)))
    },
    async requestScanUploadSlot(scanId, body) {
      return unwrap(client.POST('/v1/scans/{scan_id}/upload-slot', { ...byScan(scanId), body }))
    },
    async scanUploadFinished(scanId) {
      return unwrapEmpty(client.POST('/v1/scans/{scan_id}/uploaded', byScan(scanId)))
    },
    async scanDownloadUrl(scanId, signal) {
      return unwrap(client.GET('/v1/scans/{scan_id}/download', { ...byScan(scanId), signal }))
    },
    async putObject(url, blob, contentType) {
      // A blob read back from IndexedDB is file-backed on iOS, and an iOS home-screen web
      // app cannot hand that file to the network layer ("Load failed"), so send the bytes
      // from memory. The read stays outside the network wrapper to keep its own error.
      const body = await blob.arrayBuffer()
      await transfer(
        new Request(url, {
          method: 'PUT',
          body,
          headers: { 'Content-Type': contentType },
          // A larger recording needs longer than the base allowance to reach R2 over a slow link.
          signal: AbortSignal.timeout(putTimeoutMs(blob.size)),
        }),
      )
    },
    async getObject(url, signal, readBody = (r) => r.blob()) {
      const timeout = AbortSignal.timeout(getTimeoutMs)
      const response = await transfer(
        new Request(url, { signal: signal ? AbortSignal.any([timeout, signal]) : timeout }),
      )
      // Reading the body can still time out or drop, so it needs its own wrapper.
      return withNetworkErrors(() => readBody(response, signal))
    },
  }
}

type ApiResult = { error?: unknown; response: Response }

// openapi-fetch reads the response body after fetch resolves, so the network wrapper has to
// cover the whole call for a dropped body read to surface as a NetworkError.
async function unwrap<T>(pending: Promise<ApiResult & { data?: T }>): Promise<T> {
  const result = await withNetworkErrors(() => pending)
  if (result.data !== undefined) return result.data
  throw apiError(result)
}

async function unwrapEmpty(pending: Promise<ApiResult>): Promise<void> {
  const result = await withNetworkErrors(() => pending)
  if (!result.response.ok) throw apiError(result)
}

function apiError(result: ApiResult): ApiError {
  return new ApiError(
    result.response.status,
    isProblem(result.error) ? result.error : null,
    parseRetryAfter(result.response.headers.get('Retry-After')),
    result.response.headers.get(TRACE_ID_HEADER),
  )
}

function parseRetryAfter(value: string | null): number | null {
  return value !== null && /^\d+$/.test(value.trim()) ? Number(value) : null
}

// fetch signals an unreachable server with a bare TypeError, which is also what any
// programming error throws; give the network case its own type so callers can tell.
// A signal timeout rejects with a DOMException instead, so it needs the same treatment.
async function withNetworkErrors<T>(fn: () => Promise<T>): Promise<T> {
  try {
    return await fn()
  } catch (error) {
    // Matched by name: an abort reason can come from another realm's DOMException.
    const isTimeout =
      (error instanceof DOMException || error instanceof Error) &&
      (error.name === 'TimeoutError' || error.name === 'AbortError')
    throw error instanceof TypeError || isTimeout ? new NetworkError(error) : error
  }
}

/** Resolves after `ms`, or rejects with the signal's reason as soon as it aborts. */
function wait(ms: number, signal: AbortSignal): Promise<void> {
  return new Promise((resolve, reject) => {
    signal.throwIfAborted()
    const onAbort = () => {
      clearTimeout(timer)
      reject(signal.reason)
    }
    const timer = setTimeout(() => {
      signal.removeEventListener('abort', onAbort)
      resolve()
    }, ms)
    signal.addEventListener('abort', onAbort, { once: true })
  })
}

// An unread body holds its connection until garbage collection.
function discardBody(response: Response): void {
  void response.body?.cancel().catch(() => {})
}

function isProblem(value: unknown): value is Problem {
  return (
    typeof value === 'object' &&
    value !== null &&
    'status' in value &&
    'title' in value &&
    'detail' in value
  )
}
