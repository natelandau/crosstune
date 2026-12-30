import type { Breadcrumb } from '@sentry/react'
import { SHEETS_API_ORIGIN } from './config'

/**
 * Drop the query string from a fetch or xhr breadcrumb's url, and the path of a request for a
 * Google sheet. Query strings carry search text and presigned-URL credentials, and none of
 * these belongs in an error report.
 */
export function scrubBreadcrumbUrl(breadcrumb: Breadcrumb): Breadcrumb {
  if (breadcrumb.category !== 'fetch' && breadcrumb.category !== 'xhr') return breadcrumb
  const url = breadcrumb.data?.url
  // The path names the person's own sheet.
  if (typeof url === 'string' && url.startsWith(SHEETS_API_ORIGIN)) {
    return { ...breadcrumb, data: { ...breadcrumb.data, url: SHEETS_API_ORIGIN } }
  }
  if (typeof url !== 'string' || !url.includes('?')) return breadcrumb
  return { ...breadcrumb, data: { ...breadcrumb.data, url: url.split('?', 1)[0] } }
}
