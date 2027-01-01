import type { Breadcrumb } from '@sentry/react'
import { SHEETS_API_ORIGIN } from './config'

const STORE_API_ORIGIN = 'https://api.revenuecat.com'

/** Hosts whose paths name the person's own sheet, or the account by its Clerk ID. */
const PRIVATE_PATH_ORIGINS = [SHEETS_API_ORIGIN, STORE_API_ORIGIN]

/**
 * Drop the query string from a fetch or xhr breadcrumb's url, and the path of a request to a host
 * whose paths name the person's own data. Query strings carry search text and presigned-URL
 * credentials, and none of these belongs in an error report.
 */
export function scrubBreadcrumbUrl(breadcrumb: Breadcrumb): Breadcrumb {
  if (breadcrumb.category !== 'fetch' && breadcrumb.category !== 'xhr') return breadcrumb
  const url = breadcrumb.data?.url
  if (typeof url !== 'string') return breadcrumb
  const origin = PRIVATE_PATH_ORIGINS.find((candidate) => url.startsWith(candidate))
  if (origin) return { ...breadcrumb, data: { ...breadcrumb.data, url: origin } }
  if (!url.includes('?')) return breadcrumb
  return { ...breadcrumb, data: { ...breadcrumb.data, url: url.split('?', 1)[0] } }
}
