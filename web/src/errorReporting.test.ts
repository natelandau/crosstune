import type { ErrorEvent } from '@sentry/react'
import { describe, expect, it } from 'vitest'
import { ApiError } from './api/client'
import { sentryOptions } from './errorReporting'
import { scrubBreadcrumbUrl } from './sentryBreadcrumbs'
import { APP_VERSION } from './version'

describe('sentryOptions', () => {
  it('reports nothing without a DSN', () => {
    expect(sentryOptions({})).toBeNull()
  })

  it('tags each report with the release and environment, and scrubs query strings from network breadcrumbs', () => {
    const options = sentryOptions({
      VITE_SENTRY_DSN: 'https://key@o1.ingest.sentry.io/1',
      VITE_SENTRY_ENVIRONMENT: 'production',
    })
    expect(options?.dsn).toBe('https://key@o1.ingest.sentry.io/1')
    expect(options?.release).toBe(APP_VERSION)
    expect(options?.environment).toBe('production')
    expect(options?.beforeBreadcrumb).toBe(scrubBreadcrumbUrl)
  })

  it('names the environment development when the build sets none', () => {
    expect(
      sentryOptions({ VITE_SENTRY_DSN: 'https://key@o1.ingest.sentry.io/1' })?.environment,
    ).toBe('development')
  })

  it('collects no user info, cookies, or bodies', () => {
    const data = sentryOptions({
      VITE_SENTRY_DSN: 'https://key@o1.ingest.sentry.io/1',
    })?.dataCollection
    expect(data?.userInfo).toBe(false)
    expect(data?.cookies).toBe(false)
    expect(data?.httpBodies).toEqual([])
  })
})

describe('linking an API error to its trace', () => {
  const beforeSend = sentryOptions({
    VITE_SENTRY_DSN: 'https://key@o1.ingest.sentry.io/1',
  })?.beforeSend
  const ownTrace = { trace_id: 'b'.repeat(32), span_id: 'c'.repeat(16) }

  function sent(error: unknown) {
    const event: ErrorEvent = { type: undefined, contexts: { trace: { ...ownTrace } } }
    return beforeSend?.(event, { originalException: error })
  }

  it("puts the API's trace on the report of an API error that names one", () => {
    const error = new ApiError(500, null, null, 'a'.repeat(32))
    expect(sent(error)).toMatchObject({
      contexts: { trace: { trace_id: 'a'.repeat(32), span_id: 'c'.repeat(16) } },
    })
  })

  it.each([
    ['an API error that names no trace', new ApiError(502, null)],
    ['any other error', new Error('boom')],
  ])("keeps the report's own trace for %s", (_name, error) => {
    expect(sent(error)).toMatchObject({ contexts: { trace: ownTrace } })
  })
})
