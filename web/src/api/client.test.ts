import { afterEach, beforeEach, describe, expect, it, onTestFinished, vi } from 'vitest'
import { ApiError, NetworkError, NoTokenError, TransferError } from './client'
import type { Change } from './types'
import { sessionToken } from '../test/sessionToken'
import { testApiClient } from '../test/testApiClient'

type FetchMock = (input: Request) => Promise<Response>

function jsonResponse(body: unknown, init: ResponseInit = {}) {
  return new Response(JSON.stringify(body), {
    status: 200,
    headers: { 'content-type': 'application/json' },
    ...init,
  })
}

function problemResponse(
  status: number,
  detail = 'x',
  type = 'about:blank',
  headers: Record<string, string> = {},
) {
  return jsonResponse(
    { type, title: 'Problem', status, detail },
    { status, headers: { 'content-type': 'application/problem+json', ...headers } },
  )
}

describe('region', () => {
  it('is fetched without a session token and without an Authorization header', async () => {
    const fetch = vi.fn<FetchMock>(async () =>
      jsonResponse({ country: 'DE', consent_required: true }),
    )
    const api = testApiClient(fetch, { getToken: async () => null })
    await expect(api.region()).resolves.toEqual({ country: 'DE', consent_required: true })
    const request = fetch.mock.calls[0]![0]
    expect(new URL(request.url).pathname).toBe('/v1/region')
    expect(request.headers.has('Authorization')).toBe(false)
  })
})

describe('account created header', () => {
  const meWith = (header: string | null, onAccountCreated = vi.fn()) => {
    const headers: Record<string, string> = header === null ? {} : { 'X-Account-Created': header }
    const api = testApiClient(
      vi.fn<FetchMock>(async () => jsonResponse({}, { headers })),
      { onAccountCreated },
    )
    return { api, onAccountCreated }
  }

  it.each(['free', 'comp'])('reports an account created as %s', async (kind) => {
    const { api, onAccountCreated } = meWith(kind)
    await api.me()
    expect(onAccountCreated).toHaveBeenCalledOnce()
  })

  it.each([null, 'other'])('reports nothing for the header value %j', async (header) => {
    const { api, onAccountCreated } = meWith(header)
    await api.me()
    expect(onAccountCreated).not.toHaveBeenCalled()
  })

  it.each(['onAccountCreated', 'onFirstResponse'] as const)(
    'still returns the response when %s throws, and warns which one',
    async (name) => {
      const warn = vi.spyOn(console, 'warn').mockImplementation(() => {})
      onTestFinished(() => warn.mockRestore())
      const failure = new Error('callback failed')
      const api = testApiClient(
        vi.fn<FetchMock>(async () =>
          jsonResponse({}, { headers: { 'X-Account-Created': 'free' } }),
        ),
        {
          [name]: () => {
            throw failure
          },
        },
      )
      await expect(api.me()).resolves.toEqual({})
      expect(warn).toHaveBeenCalledWith(expect.stringContaining(name), failure)
    },
  )

  it('reports the first response once across calls', async () => {
    const onFirstResponse = vi.fn()
    const api = testApiClient(
      vi.fn<FetchMock>(async () => jsonResponse({})),
      { onFirstResponse },
    )
    await api.me()
    await api.me()
    expect(onFirstResponse).toHaveBeenCalledOnce()
  })

  it('reports the first response after the account it created', async () => {
    const calls: string[] = []
    const api = testApiClient(
      vi.fn<FetchMock>(async () => jsonResponse({}, { headers: { 'X-Account-Created': 'free' } })),
      {
        onAccountCreated: () => calls.push('accountCreated'),
        onFirstResponse: () => calls.push('firstResponse'),
      },
    )
    await api.me()
    expect(calls).toEqual(['accountCreated', 'firstResponse'])
  })

  it.each([401, 404, 503])('reports no first response for status %i', async (status) => {
    const onFirstResponse = vi.fn()
    const api = testApiClient(
      vi.fn<FetchMock>(async () => problemResponse(status)),
      { onFirstResponse, gatewayRetryDelaysMs: [0, 0, 0, 0, 0] },
    )
    await expect(api.me()).rejects.toMatchObject({ status })
    expect(onFirstResponse).not.toHaveBeenCalled()
  })

  it('reports the first successful response after an error', async () => {
    const onFirstResponse = vi.fn()
    const fetchMock = vi
      .fn<FetchMock>()
      .mockImplementationOnce(async () => problemResponse(404))
      .mockImplementationOnce(async () => jsonResponse({}))
    const api = testApiClient(fetchMock, { onFirstResponse })
    await expect(api.me()).rejects.toMatchObject({ status: 404 })
    await api.me()
    expect(onFirstResponse).toHaveBeenCalledOnce()
  })

  it('reports the first response only after gateway retries end', async () => {
    const onFirstResponse = vi.fn()
    const fetchMock = vi
      .fn<FetchMock>()
      .mockImplementationOnce(async () => problemResponse(502))
      .mockImplementationOnce(async () => jsonResponse({}))
    const api = testApiClient(fetchMock, { onFirstResponse, gatewayRetryDelaysMs: [0] })
    await api.me()
    expect(fetchMock).toHaveBeenCalledTimes(2)
    expect(onFirstResponse).toHaveBeenCalledOnce()
  })
})

// Resolves when the request's signal aborts, the way a real fetch rejects on a timeout.
function stalledFetch(input: Request) {
  return new Promise<Response>((_resolve, reject) => {
    input.signal.addEventListener('abort', () => {
      reject(new DOMException('timed out', 'TimeoutError'))
    })
  })
}

describe('createApiClient', () => {
  it('attaches the bearer token, the client version, and the platform', async () => {
    const fetchMock = vi.fn<FetchMock>(async () => jsonResponse({ results: [] }))
    await testApiClient(fetchMock, { clientVersion: '1.2.3' }).push([])
    const request = fetchMock.mock.calls[0]![0]
    expect(request.url).toBe('http://api.test/v1/sync/push')
    expect(request.headers.get('authorization')).toBe(`Bearer ${sessionToken('user_a')}`)
    expect(request.headers.get('x-client-version')).toBe('1.2.3')
    expect(request.headers.get('x-client-platform')).toBe('web')
  })

  it('sends since as a query parameter on pull', async () => {
    const fetchMock = vi.fn<FetchMock>(async () =>
      jsonResponse({ rows: [], next_since: 7, has_more: false }),
    )
    const page = await testApiClient(fetchMock).pull(7)
    expect(page.next_since).toBe(7)
    expect(fetchMock.mock.calls[0]![0].url).toBe('http://api.test/v1/sync/pull?since=7')
  })

  it('throws NoTokenError without calling fetch when there is no session', async () => {
    const fetchMock = vi.fn<FetchMock>()
    const api = testApiClient(fetchMock, { baseUrl: '', getToken: async () => null })
    await expect(api.pull(0)).rejects.toBeInstanceOf(NoTokenError)
    expect(fetchMock).not.toHaveBeenCalled()
  })

  it.each([
    ['its own user', sessionToken('user_a'), true],
    ['another user', sessionToken('user_b'), false],
    ['no subject', 'opaque-token', false],
  ])('bound to one user, sends a token for %s only', async (_case, token, sends) => {
    const fetchMock = vi.fn<FetchMock>(async () =>
      jsonResponse({ rows: [], next_since: 0, has_more: false }),
    )
    const api = testApiClient(fetchMock, { userId: 'user_a', getToken: async () => token })
    if (sends) await expect(api.pull(0)).resolves.toBeDefined()
    else await expect(api.pull(0)).rejects.toBeInstanceOf(NoTokenError)
    expect(fetchMock).toHaveBeenCalledTimes(sends ? 1 : 0)
  })

  it('wraps a failed fetch in NetworkError and leaves other throws alone', async () => {
    const client = (error: unknown) =>
      testApiClient(async () => {
        throw error
      })
    await expect(client(new TypeError('Failed to fetch')).pull(0)).rejects.toBeInstanceOf(
      NetworkError,
    )
    await expect(client(new RangeError('boom')).pull(0)).rejects.toBeInstanceOf(RangeError)
  })

  it('wraps a failed response body read in NetworkError', async () => {
    const fetchMock = vi.fn<FetchMock>(async () => {
      const response = jsonResponse({ rows: [], next_since: 0, has_more: false })
      vi.spyOn(response, 'text').mockRejectedValue(new TypeError('network read failed'))
      vi.spyOn(response, 'json').mockRejectedValue(new TypeError('network read failed'))
      return response
    })
    await expect(testApiClient(fetchMock).pull(0)).rejects.toBeInstanceOf(NetworkError)
  })

  it('wraps a token lookup that cannot reach the network in NetworkError', async () => {
    const api = testApiClient(vi.fn<FetchMock>(), {
      getToken: async () => {
        throw new TypeError('Failed to fetch')
      },
    })
    await expect(api.pull(0)).rejects.toBeInstanceOf(NetworkError)
  })

  it('aborts a stalled API request once its timeout elapses and reports it as a network error', async () => {
    const api = testApiClient(vi.fn(stalledFetch), { apiTimeoutMs: 5 })
    await expect(api.pull(0)).rejects.toBeInstanceOf(NetworkError)
  })

  it('turns a problem response into ApiError', async () => {
    const api = testApiClient(async () => problemResponse(401, 'nope'))
    await expect(api.resolveLink('https://youtu.be/x')).rejects.toSatisfy(
      (error) =>
        error instanceof ApiError && error.status === 401 && error.problem?.detail === 'nope',
    )
  })

  it.each([
    ['names the trace the API sent', { 'X-Trace-ID': 'a'.repeat(32) }, 'a'.repeat(32)],
    ['names no trace when the API sent none', {}, null],
  ])('%s on an ApiError', async (_name, headers, traceId) => {
    const api = testApiClient(async () => problemResponse(500, 'x', 'about:blank', headers))
    await expect(api.resolveLink('https://youtu.be/x')).rejects.toSatisfy(
      (error) => error instanceof ApiError && error.traceId === traceId,
    )
  })

  it('searches with a JSON body and reads Retry-After from a 429', async () => {
    const sent: { method: string; url: string; body: unknown }[] = []
    const api = testApiClient(async (input) => {
      sent.push({ method: input.method, url: input.url, body: await input.clone().json() })
      return sent.length === 1
        ? Response.json({ groups: [] })
        : new Response(JSON.stringify({ type: 'about:blank', title: 'Too Many', status: 429 }), {
            status: 429,
            headers: { 'Content-Type': 'application/problem+json', 'Retry-After': '7' },
          })
    })
    await expect(api.searchRecordings('so', ['apple_music', 'tidal'], 'IE')).resolves.toEqual({
      groups: [],
    })
    expect(sent[0]).toEqual({
      method: 'POST',
      url: 'http://api.test/v1/links/search',
      body: { q: 'so', providers: ['apple_music', 'tidal'], country: 'IE' },
    })
    await expect(api.searchRecordings('so', ['tidal'], 'IE')).rejects.toSatisfy(
      (error) => error instanceof ApiError && error.status === 429 && error.retryAfterSeconds === 7,
    )
  })

  it('sends the point a place search leans toward', async () => {
    const urls: string[] = []
    const api = testApiClient(async (input) => {
      urls.push(input.url)
      return Response.json({ results: [] })
    })
    await api.searchPlaces('Galax', { lat: 36.66, lon: -80.92 })
    const url = new URL(urls[0]!)
    expect(url.searchParams.get('lat')).toBe('36.66')
    expect(url.searchParams.get('lon')).toBe('-80.92')
  })

  describe('reversePlace', () => {
    const place = { name: 'Galax', address: 'Galax, VA', lat: 36.66, lon: -80.92 }
    const respondWith = (status: number) => {
      const urls: string[] = []
      const api = testApiClient(async (input) => {
        urls.push(input.url)
        return status === 200
          ? Response.json(place)
          : Response.json({ type: 'about:blank', title: 'x', status }, { status })
      })
      return { api, urls }
    }

    it('returns the place at a point', async () => {
      const { api, urls } = respondWith(200)
      await expect(api.reversePlace(36.66, -80.92)).resolves.toEqual(place)
      const url = new URL(urls[0]!)
      expect(url.pathname).toBe('/v1/places/reverse')
      expect(url.searchParams.get('lat')).toBe('36.66')
      expect(url.searchParams.get('lon')).toBe('-80.92')
    })

    it('resolves null on 404', async () => {
      await expect(respondWith(404).api.reversePlace(1, 2)).resolves.toBeNull()
    })

    it('throws an ApiError on other errors', async () => {
      await expect(respondWith(500).api.reversePlace(1, 2)).rejects.toSatisfy(
        (error) => error instanceof ApiError && error.status === 500,
      )
    })
  })

  it('searches places by text', async () => {
    const urls: string[] = []
    const results = [
      { name: 'Galax, VA', lat: 36.66, lon: -80.92, title: 'Galax, VA', subtitle: null },
    ]
    const api = testApiClient(async (input) => {
      urls.push(input.url)
      return Response.json({ results })
    })
    await expect(api.searchPlaces('Galax')).resolves.toEqual({ results })
    const url = new URL(urls[0]!)
    expect(url.pathname).toBe('/v1/places/search')
    expect(url.searchParams.get('q')).toBe('Galax')
  })

  it('fetches a MapKit token and a snapshot url', async () => {
    const urls: string[] = []
    const api = testApiClient(async (input) => {
      urls.push(input.url)
      return input.url.includes('mapkit-token')
        ? Response.json({ token: 'jwt', expires_at: '2026-10-21T00:30:00Z' })
        : Response.json({ url: 'https://snapshot.test/a.png' })
    })
    await expect(api.mapKitToken()).resolves.toMatchObject({ token: 'jwt' })
    await expect(
      api.placeSnapshot({
        lat: 36.66,
        lon: -80.92,
        accuracy_m: 80,
        width: 100,
        height: 80,
        scheme: 'dark',
      }),
    ).resolves.toEqual({ url: 'https://snapshot.test/a.png' })
    const token = new URL(urls[0]!)
    expect(token.pathname).toBe('/v1/places/mapkit-token')
    expect(token.searchParams.get('origin')).toBe(window.location.origin)
    const snapshot = new URL(urls[1]!)
    expect(snapshot.pathname).toBe('/v1/places/snapshot')
    expect(Object.fromEntries(snapshot.searchParams)).toEqual({
      lat: '36.66',
      lon: '-80.92',
      accuracy_m: '80',
      width: '100',
      height: '80',
      scheme: 'dark',
    })
  })

  it('sends DELETE /v1/me and resolves on 204', async () => {
    const fetchMock = vi.fn<FetchMock>(async (input) => {
      expect(input.method).toBe('DELETE')
      expect(input.url).toBe('http://api.test/v1/me')
      return new Response(null, { status: 204 })
    })
    await expect(testApiClient(fetchMock).deleteAccount()).resolves.toBeUndefined()
  })

  it('sends no body with a delete that has no Apple code', async () => {
    const fetchMock = vi.fn<FetchMock>(async (input) => {
      expect(await input.text()).toBe('')
      return new Response(null, { status: 204 })
    })
    await testApiClient(fetchMock).deleteAccount()
    expect(fetchMock).toHaveBeenCalledOnce()
  })

  it('sends an Apple code as the web client', async () => {
    const fetchMock = vi.fn<FetchMock>(async (input) => {
      expect(await input.json()).toEqual({ apple_authorization_code: 'c1', apple_client: 'web' })
      return new Response(null, { status: 204 })
    })
    await testApiClient(fetchMock).deleteAccount({ appleAuthorizationCode: 'c1' })
    expect(fetchMock).toHaveBeenCalledOnce()
  })

  it('throws ApiError when deleteAccount gets a 502', async () => {
    const fetchMock = vi.fn<FetchMock>(async () => problemResponse(502, 'down'))
    const api = testApiClient(fetchMock, { gatewayRetryDelaysMs: [] })
    await expect(api.deleteAccount()).rejects.toSatisfy(
      (error) => error instanceof ApiError && error.status === 502,
    )
    expect(fetchMock).toHaveBeenCalledTimes(1)
  })

  it('requests an upload slot and reports the problem type on refusal', async () => {
    const api = testApiClient(async (input) => {
      expect(input.url).toContain('/v1/recordings/r1/upload-slot')
      expect(await input.json()).toEqual({ bytes: 10, content_type: 'audio/mp4' })
      return problemResponse(413, 'full', 'urn:crosstune:quota-exceeded')
    })
    await expect(
      api.requestUploadSlot('r1', { bytes: 10, content_type: 'audio/mp4' }),
    ).rejects.toMatchObject({
      status: 413,
      problemType: 'urn:crosstune:quota-exceeded',
    })
  })

  it('calls the scan slot, confirm, and download routes', async () => {
    const calls: string[] = []
    const api = testApiClient(async (input) => {
      calls.push(`${input.method} ${new URL(input.url).pathname}`)
      if (input.url.endsWith('/upload-slot')) {
        expect(await input.json()).toEqual({ bytes: 10, content_type: 'image/jpeg' })
      }
      if (input.url.endsWith('/uploaded')) return new Response(null, { status: 204 })
      return Response.json({ url: 'https://r2/x', expires_at: '2999-01-01T00:00:00Z' })
    })
    await api.requestScanUploadSlot('p1', { bytes: 10, content_type: 'image/jpeg' })
    await api.scanUploadFinished('p1')
    expect(await api.scanDownloadUrl('p1')).toMatchObject({ url: 'https://r2/x' })
    expect(calls).toEqual([
      'POST /v1/scans/p1/upload-slot',
      'POST /v1/scans/p1/uploaded',
      'GET /v1/scans/p1/download',
    ])
  })

  describe('presigned transfers', () => {
    // Vitest's jsdom Request shim converts a Blob body through fields laid out for an
    // older jsdom Blob than the one this repo pins; its native Request, one prototype
    // up, handles a real Blob body correctly, so these tests talk to that directly.
    beforeEach(() => {
      vi.stubGlobal('Request', Object.getPrototypeOf(Request) as typeof Request)
    })
    afterEach(() => {
      vi.unstubAllGlobals()
    })

    it('puts and gets objects at presigned URLs without the bearer token', async () => {
      const api = testApiClient(async (input) => {
        expect(input.headers.get('Authorization')).toBeNull()
        if (input.method === 'PUT') {
          expect(input.headers.get('Content-Type')).toBe('audio/mp4')
          expect(await input.text()).toBe('abc')
          return new Response(null, { status: 200 })
        }
        return new Response('xyz', { status: 200, headers: { 'content-type': 'audio/mp4' } })
      })
      await api.putObject('https://r2/put', new Blob(['abc']), 'audio/mp4')
      expect(await (await api.getObject('https://r2/get')).text()).toBe('xyz')
    })

    it('reads the blob into memory before the PUT so the request never carries a file-backed body', async () => {
      const blob = new Blob(['abc'])
      const read = vi.spyOn(blob, 'arrayBuffer')
      const fetchMock = vi.fn<FetchMock>(async (input) => {
        expect(read).toHaveBeenCalledTimes(1)
        expect(await input.text()).toBe('abc')
        return new Response(null, { status: 200 })
      })
      await testApiClient(fetchMock).putObject('https://r2/put', blob, 'audio/mp4')
      expect(fetchMock).toHaveBeenCalledTimes(1)
    })

    it('aborts a stalled PUT once its timeout elapses and reports it as a network error', async () => {
      const api = testApiClient(vi.fn(stalledFetch), { putTimeoutMs: () => 5 })
      await expect(
        api.putObject('https://r2/put', new Blob(['abc']), 'audio/mp4'),
      ).rejects.toBeInstanceOf(NetworkError)
    })

    it('does not retry a presigned transfer', async () => {
      const fetchMock = vi.fn<FetchMock>(async () => new Response(null, { status: 502 }))
      const api = testApiClient(fetchMock, { gatewayRetryDelaysMs: [0, 0, 0, 0, 0] })
      await expect(
        api.putObject('https://r2/put', new Blob(['abc']), 'audio/mp4'),
      ).rejects.toSatisfy((error) => error instanceof TransferError && error.status === 502)
      expect(fetchMock).toHaveBeenCalledTimes(1)
    })
  })

  it('reports an unreadable blob as its own error, not a network failure', async () => {
    const blob = new Blob(['abc'])
    vi.spyOn(blob, 'arrayBuffer').mockRejectedValue(
      new TypeError('The object can not be found here.'),
    )
    const fetchMock = vi.fn<FetchMock>()
    const api = testApiClient(fetchMock)
    await expect(api.putObject('https://r2/put', blob, 'audio/mp4')).rejects.toThrow(
      'The object can not be found here.',
    )
    await expect(api.putObject('https://r2/put', blob, 'audio/mp4')).rejects.not.toBeInstanceOf(
      NetworkError,
    )
    expect(fetchMock).not.toHaveBeenCalled()
  })

  it('wraps a failed object transfer as a network error', async () => {
    const api = testApiClient(async () => {
      throw new TypeError('Failed to fetch')
    })
    await expect(api.getObject('https://r2/get')).rejects.toBeInstanceOf(NetworkError)
  })

  it('wraps a failed object body read as a network error', async () => {
    const api = testApiClient(async () => {
      const response = new Response('xyz', { status: 200 })
      vi.spyOn(response, 'blob').mockRejectedValue(new TypeError('network read failed'))
      return response
    })
    await expect(api.getObject('https://r2/get')).rejects.toBeInstanceOf(NetworkError)
  })

  it('getObject hands the response to a body reader and returns what it reads', async () => {
    const api = testApiClient(async () => new Response('xyz', { status: 200 }))
    const readBody = vi.fn(async (response: Response, _signal?: AbortSignal) => {
      expect(await response.text()).toBe('xyz')
      return new Blob(['staged'])
    })
    const { signal } = new AbortController()
    const blob = await api.getObject('https://r2/get', signal, readBody)
    expect(await blob.text()).toBe('staged')
    expect(readBody.mock.calls[0]![1]).toBe(signal)
  })

  it("getObject turns a body reader's dropped connection into a NetworkError", async () => {
    const api = testApiClient(async () => new Response('xyz', { status: 200 }))
    const readBody = async () => {
      throw new TypeError('network')
    }
    await expect(api.getObject('https://r2/get', undefined, readBody)).rejects.toBeInstanceOf(
      NetworkError,
    )
  })

  it("getObject passes a body reader's other errors through unchanged", async () => {
    const api = testApiClient(async () => new Response('xyz', { status: 200 }))
    const readBody = async () => {
      throw new DOMException('full', 'QuotaExceededError')
    }
    await expect(api.getObject('https://r2/get', undefined, readBody)).rejects.toSatisfy(
      (error) => (error as Error).name === 'QuotaExceededError',
    )
  })

  it('turns a non-2xx object transfer into a TransferError', async () => {
    const api = testApiClient(async () => new Response(null, { status: 404 }))
    await expect(api.getObject('https://r2/get')).rejects.toSatisfy(
      (error) => error instanceof TransferError && error.status === 404,
    )
  })

  it("stops a GET when its caller's signal aborts", async () => {
    const fetchMock = vi.fn(stalledFetch)
    const api = testApiClient(fetchMock)
    const controller = new AbortController()
    const got = api.getObject('https://r2/get', controller.signal)
    await expect.poll(() => fetchMock.mock.calls.length).toBe(1)
    controller.abort()
    await expect(got).rejects.toBeInstanceOf(NetworkError)
  })

  it.each(['downloadUrl', 'scanDownloadUrl'] as const)(
    "stops %s when its caller's signal aborts",
    async (method) => {
      const fetchMock = vi.fn(stalledFetch)
      const api = testApiClient(fetchMock)
      const controller = new AbortController()
      const got = api[method]('r1', controller.signal)
      await expect.poll(() => fetchMock.mock.calls.length).toBe(1)
      controller.abort()
      await expect(got).rejects.toBeInstanceOf(NetworkError)
    },
  )

  it("stops waiting between gateway retries when its caller's signal aborts", async () => {
    const fetchMock = vi.fn<FetchMock>(async () => problemResponse(502))
    const api = testApiClient(fetchMock, { gatewayRetryDelaysMs: [60_000] })
    const controller = new AbortController()
    const got = api.downloadUrl('r1', controller.signal)
    await expect.poll(() => fetchMock.mock.calls.length).toBe(1)
    controller.abort()
    await expect(got).rejects.toBeInstanceOf(NetworkError)
    expect(fetchMock).toHaveBeenCalledTimes(1)
  })

  it('aborts a stalled GET once its timeout elapses and reports it as a network error', async () => {
    const api = testApiClient(vi.fn(stalledFetch), { getTimeoutMs: 5 })
    await expect(api.getObject('https://r2/get')).rejects.toBeInstanceOf(NetworkError)
  })
})

describe('gateway retries', () => {
  const clientWith = (fetchMock: FetchMock) =>
    testApiClient(fetchMock, { gatewayRetryDelaysMs: [0, 0, 0, 0, 0] })

  it('retries a 502 and resolves', async () => {
    const fetchMock = vi
      .fn<FetchMock>()
      .mockImplementationOnce(async () => problemResponse(502))
      .mockImplementationOnce(async () => problemResponse(504))
      .mockImplementationOnce(async () =>
        jsonResponse({ rows: [], next_since: 3, has_more: false }),
      )
    const page = await clientWith(fetchMock).pull(0)
    expect(page.next_since).toBe(3)
    expect(fetchMock).toHaveBeenCalledTimes(3)
  })

  it('releases the body of each response it retries past', async () => {
    const gateway = problemResponse(502)
    const fetchMock = vi
      .fn<FetchMock>()
      .mockImplementationOnce(async () => gateway)
      .mockImplementationOnce(async () =>
        jsonResponse({ rows: [], next_since: 0, has_more: false }),
      )
    await clientWith(fetchMock).pull(0)
    expect(gateway.bodyUsed).toBe(true)
  })

  it('gives up after five retries', async () => {
    const fetchMock = vi.fn<FetchMock>(async () => problemResponse(502))
    await expect(clientWith(fetchMock).pull(0)).rejects.toSatisfy(
      (error) => error instanceof ApiError && error.status === 502,
    )
    expect(fetchMock).toHaveBeenCalledTimes(6)
  })

  it('does not retry a 503', async () => {
    const fetchMock = vi.fn<FetchMock>(async () => problemResponse(503))
    await expect(clientWith(fetchMock).pull(0)).rejects.toMatchObject({ status: 503 })
    expect(fetchMock).toHaveBeenCalledTimes(1)
  })

  it('resends the body on a retry', async () => {
    const bodies: string[] = []
    const fetchMock = vi
      .fn<FetchMock>()
      .mockImplementationOnce(async (input) => {
        bodies.push(await input.text())
        return problemResponse(502)
      })
      .mockImplementationOnce(async (input) => {
        bodies.push(await input.text())
        return jsonResponse({ results: [] })
      })
    const change = { table: 'tunes', row: { id: 't1' } } as unknown as Change
    await clientWith(fetchMock).push([change])
    expect(bodies).toHaveLength(2)
    expect(bodies[0]).not.toBe('')
    expect(bodies[1]).toBe(bodies[0])
  })
})
