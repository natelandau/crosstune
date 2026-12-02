import * as Sentry from '@sentry/react'
import { ApiError } from './api/client'
import { scrubBreadcrumbUrl } from './sentryBreadcrumbs'
import { APP_VERSION } from './version'

interface ReportingEnv {
  VITE_SENTRY_DSN?: string
  VITE_SENTRY_ENVIRONMENT?: string
}

const DENIED_HEADERS = ['forwarded', '-ip', 'remote-', 'via', '-user']

/** Sentry's options for this build, or null when no DSN is set and nothing reports. */
export function sentryOptions(env: ReportingEnv): Sentry.BrowserOptions | null {
  if (!env.VITE_SENTRY_DSN) return null
  return {
    dsn: env.VITE_SENTRY_DSN,
    release: APP_VERSION,
    environment: env.VITE_SENTRY_ENVIRONMENT ?? 'development',
    beforeBreadcrumb: scrubBreadcrumbUrl,
    beforeSend: linkApiTrace,
    // A click breadcrumb copies the clicked control's aria-label, and labels carry list and
    // tune names, which the privacy policy keeps out of error reports.
    integrations: [Sentry.breadcrumbsIntegration({ dom: false })],
    // Sentry's defaults collect user info, cookies, and request and response bodies, and bodies
    // carry a user's own tunes. This is Sentry's documented restrictive baseline.
    dataCollection: {
      userInfo: false,
      cookies: false,
      httpHeaders: { request: { deny: DENIED_HEADERS }, response: { deny: DENIED_HEADERS } },
      httpBodies: [],
      urlQueryParams: { deny: DENIED_HEADERS },
      genAI: { inputs: false, outputs: false },
      databaseQueryData: false,
      queues: false,
      graphQL: { document: false, variables: false },
    },
  }
}

/** Puts the API's trace on the report of an API error, so Sentry shows it beside the API's event. */
function linkApiTrace(event: Sentry.ErrorEvent, hint: Sentry.EventHint): Sentry.ErrorEvent {
  const error = hint.originalException
  if (!(error instanceof ApiError) || error.traceId === null) return event
  // Sentry gives every report a trace before this runs; one with none stays unlinked.
  const trace = event.contexts?.trace
  if (!trace) return event
  event.contexts = { ...event.contexts, trace: { ...trace, trace_id: error.traceId } }
  return event
}

export function startErrorReporting(env: ReportingEnv = import.meta.env): void {
  const options = sentryOptions(env)
  if (options) Sentry.init(options)
}
