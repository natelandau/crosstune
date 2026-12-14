// @vitest-environment node
import { describe, expect, it, vi } from 'vitest'
import { handleRequest, type Env } from './index'

function makeEnv(overrides: Partial<Env> = {}): Env {
  return {
    WORKER_NAME: 'crosstune-web',
    API_ORIGIN_PRODUCTION: 'https://api.example.com',
    API_ORIGIN_DEVELOPMENT: 'https://api-development.up.railway.app',
    PREVIEW_API_ORIGINS: { get: async () => null },
    ASSETS: { fetch: async () => new Response('asset', { status: 200 }) },
    ...overrides,
  }
}

function sentRequest(upstream: ReturnType<typeof vi.fn>): Request {
  const first = upstream.mock.calls[0]?.[0]
  if (!(first instanceof Request)) throw new Error('upstream was not called with a Request')
  return first
}

describe('handleRequest', () => {
  it('tells the API the caller country from the edge', async () => {
    const upstream = vi.fn(async () => new Response('ok'))
    const request = Object.assign(new Request('https://example.com/v1/me'), {
      cf: { country: 'DE' },
    })
    await handleRequest(request, makeEnv(), upstream)
    expect(sentRequest(upstream).headers.get('x-crosstune-country')).toBe('DE')
  })

  it('overwrites a client-sent country header with the edge value', async () => {
    const upstream = vi.fn(async () => new Response('ok'))
    const request = Object.assign(
      new Request('https://example.com/v1/me', { headers: { 'x-crosstune-country': 'US' } }),
      { cf: { country: 'DE' } },
    )
    await handleRequest(request, makeEnv(), upstream)
    expect(sentRequest(upstream).headers.get('x-crosstune-country')).toBe('DE')
  })

  it('sends no country header when the edge gives none', async () => {
    const upstream = vi.fn(async () => new Response('ok'))
    const request = new Request('https://example.com/v1/me', {
      headers: { 'x-crosstune-country': 'US' },
    })
    await handleRequest(request, makeEnv(), upstream)
    expect(sentRequest(upstream).headers.get('x-crosstune-country')).toBeNull()
  })

  it.each(['x-forwarded-for', 'x-real-ip', 'x-crosstune-client-ip', 'x-crosstune-proxy-secret'])(
    'drops a client-sent %s header',
    async (header) => {
      const upstream = vi.fn(async () => new Response('ok'))
      const request = new Request('https://example.com/v1/me', {
        headers: { [header]: '203.0.113.7' },
      })
      await handleRequest(request, makeEnv(), upstream)
      expect(sentRequest(upstream).headers.get(header)).toBeNull()
    },
  )

  it('sends the visitor IP with the shared secret when the secret is set', async () => {
    const upstream = vi.fn(async () => new Response('ok'))
    const request = new Request('https://example.com/v1/me', {
      headers: {
        'cf-connecting-ip': '203.0.113.9',
        'x-crosstune-client-ip': '198.51.100.1',
        'x-crosstune-proxy-secret': 'guess',
      },
    })
    await handleRequest(request, makeEnv({ PROXY_SECRET: 's3' }), upstream)
    const sent = sentRequest(upstream).headers
    expect(sent.get('x-crosstune-client-ip')).toBe('203.0.113.9')
    expect(sent.get('x-crosstune-proxy-secret')).toBe('s3')
  })

  it.each([
    { name: 'no secret is set', url: 'https://example.com/v1/me', secret: undefined },
    {
      name: 'the API is not production',
      url: 'https://feat-x-crosstune-web.acme.workers.dev/v1/me',
      secret: 's3',
    },
  ])('sends neither header when $name', async ({ url, secret }) => {
    const upstream = vi.fn(async () => new Response('ok'))
    const request = new Request(url, { headers: { 'cf-connecting-ip': '203.0.113.9' } })
    await handleRequest(request, makeEnv({ PROXY_SECRET: secret }), upstream)
    const sent = sentRequest(upstream).headers
    expect(sent.get('x-crosstune-client-ip')).toBeNull()
    expect(sent.get('x-crosstune-proxy-secret')).toBeNull()
  })

  it('proxies /v1 on the custom domain to the production API', async () => {
    const upstream = vi.fn(async () => new Response('ok'))
    const request = new Request('https://example.com/v1/sync/pull?since=3', {
      headers: { authorization: 'Bearer t', cookie: '__session=abc' },
    })
    await handleRequest(request, makeEnv(), upstream)
    const sent = sentRequest(upstream)
    expect(sent.url).toBe('https://api.example.com/v1/sync/pull?since=3')
    expect(sent.method).toBe('GET')
    expect(sent.headers.get('authorization')).toBe('Bearer t')
    expect(sent.headers.get('cookie')).toBeNull()
    expect(sent.redirect).toBe('manual')
  })

  it('proxies a named Preview to the origin stored for its name', async () => {
    const upstream = vi.fn(async () => new Response('ok'))
    const env = makeEnv({
      PREVIEW_API_ORIGINS: { get: async () => 'https://api-pr-7.up.railway.app' },
    })
    const request = new Request('https://feat-x-crosstune-web.acme.workers.dev/v1/me')
    await handleRequest(request, env, upstream)
    expect(sentRequest(upstream).url).toBe('https://api-pr-7.up.railway.app/v1/me')
  })

  it('forwards the method and body of a push', async () => {
    const upstream = vi.fn(async () => new Response('ok'))
    const request = new Request('https://example.com/v1/sync/push', {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: '{"changes":[]}',
    })
    await handleRequest(request, makeEnv(), upstream)
    const sent = sentRequest(upstream)
    expect(sent.method).toBe('POST')
    expect(sent.headers.get('content-type')).toBe('application/json')
    expect(await sent.text()).toBe('{"changes":[]}')
  })

  it('returns the upstream response as is', async () => {
    const upstream = vi.fn(
      async () =>
        new Response('{"status":401}', {
          status: 401,
          headers: { 'content-type': 'application/problem+json' },
        }),
    )
    const response = await handleRequest(
      new Request('https://example.com/v1/me'),
      makeEnv(),
      upstream,
    )
    expect(response.status).toBe(401)
    expect(response.headers.get('content-type')).toBe('application/problem+json')
    expect(await response.text()).toBe('{"status":401}')
  })

  it('answers a failed upstream fetch with a problem document', async () => {
    const upstream = vi.fn(async () => {
      throw new Error('network down')
    })
    const response = await handleRequest(
      new Request('https://example.com/v1/me'),
      makeEnv(),
      upstream,
    )
    expect(response.status).toBe(502)
    expect(response.headers.get('content-type')).toBe('application/problem+json')
    expect(response.headers.get('cache-control')).toBe('no-store')
    const body = await response.json()
    expect(body).toMatchObject({ status: 502 })
  })

  it('serves every other path from the assets binding', async () => {
    const upstream = vi.fn(async () => new Response('should not be called'))
    const assets = vi.fn(async () => new Response('<div id="root">', { status: 200 }))
    const env = makeEnv({ ASSETS: { fetch: assets } })
    const response = await handleRequest(
      new Request('https://example.com/tunes/new'),
      env,
      upstream,
    )
    expect(await response.text()).toBe('<div id="root">')
    expect(upstream).not.toHaveBeenCalled()
  })
})
