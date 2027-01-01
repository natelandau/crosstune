import { describe, expect, it } from 'vitest'
import { DATABASE_NAME_PREFIX } from './db/names'
import { scrubBreadcrumb } from './sentryBreadcrumbs'

describe('scrubBreadcrumb', () => {
  it('strips the query string from a fetch breadcrumb to an r2 host', () => {
    const breadcrumb = {
      category: 'fetch',
      data: { url: 'https://crosstune-audio.r2.cloudflarestorage.com/rec/1?X-Amz-Signature=abc' },
    }
    expect(scrubBreadcrumb(breadcrumb)).toEqual({
      category: 'fetch',
      data: { url: 'https://crosstune-audio.r2.cloudflarestorage.com/rec/1' },
    })
  })

  it('strips the query string from an xhr breadcrumb', () => {
    const breadcrumb = {
      category: 'xhr',
      data: { url: 'https://bucket.r2.cloudflarestorage.com/x?sig=abc' },
    }
    expect(scrubBreadcrumb(breadcrumb).data?.url).toBe('https://bucket.r2.cloudflarestorage.com/x')
  })

  it('strips the query string from a breadcrumb to the API', () => {
    const breadcrumb = {
      category: 'fetch',
      data: { url: 'https://api.crosstune.app/v1/links/search?q=x' },
    }
    expect(scrubBreadcrumb(breadcrumb).data?.url).toBe('https://api.crosstune.app/v1/links/search')
  })

  it('strips the query string from a relative url', () => {
    const breadcrumb = { category: 'fetch', data: { url: '/v1/x?q=1' } }
    expect(scrubBreadcrumb(breadcrumb).data?.url).toBe('/v1/x')
  })

  it.each([
    {
      names: "the person's Google sheet",
      url: 'https://sheets.googleapis.com/v4/spreadsheets/abc/values:batchGet',
      origin: 'https://sheets.googleapis.com',
    },
    {
      names: 'the account to the store',
      url: 'https://api.revenuecat.com/v1/subscribers/user_1/offerings',
      origin: 'https://api.revenuecat.com',
    },
  ])('keeps only the host of a request whose path names $names', ({ url, origin }) => {
    expect(scrubBreadcrumb({ category: 'fetch', data: { url } }).data?.url).toBe(origin)
  })

  it('leaves a url with no query string untouched', () => {
    const breadcrumb = { category: 'fetch', data: { url: 'https://api.crosstune.app/v1/me' } }
    expect(scrubBreadcrumb(breadcrumb)).toBe(breadcrumb)
  })

  it('drops the account from a console warning that names its database', () => {
    const warning = `Another connection wants to upgrade database '${DATABASE_NAME_PREFIX}user_1'. Closing`
    const scrubbed = scrubBreadcrumb({
      category: 'console',
      level: 'warning',
      message: warning,
      data: { arguments: [warning], logger: 'console' },
    })
    expect(JSON.stringify(scrubbed)).not.toContain('user_1')
    expect(scrubbed.message).toContain('wants to upgrade database')
  })

  it('leaves a console breadcrumb that names no database untouched', () => {
    const breadcrumb = { category: 'console', message: 'billing', data: { arguments: ['billing'] } }
    expect(scrubBreadcrumb(breadcrumb)).toBe(breadcrumb)
  })

  it('leaves a click breadcrumb untouched', () => {
    const breadcrumb = { category: 'ui.click', message: 'button' }
    expect(scrubBreadcrumb(breadcrumb)).toBe(breadcrumb)
  })

  it('leaves a breadcrumb with no url untouched', () => {
    const breadcrumb = { category: 'fetch', data: { method: 'GET' } }
    expect(scrubBreadcrumb(breadcrumb)).toBe(breadcrumb)
  })
})
