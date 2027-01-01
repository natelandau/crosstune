import type { Breadcrumb } from '@sentry/react'
import { SHEETS_API_ORIGIN } from './config'
import { DATABASE_NAME_PREFIX } from './db/names'

const STORE_API_ORIGIN = 'https://api.revenuecat.com'

/** Hosts whose paths name the person's own sheet, or the account by its Clerk ID. */
const PRIVATE_PATH_ORIGINS = [SHEETS_API_ORIGIN, STORE_API_ORIGIN]

/** A user database's name, which ends in the account's Clerk ID. Dexie's own warnings hold it. */
const DATABASE_NAME = new RegExp(`${DATABASE_NAME_PREFIX}[\\w-]+`, 'g')

/** Remove what names the person or their data from a breadcrumb before an error report holds it. */
export function scrubBreadcrumb(breadcrumb: Breadcrumb): Breadcrumb {
  if (breadcrumb.category === 'console') return scrubConsole(breadcrumb)
  if (breadcrumb.category === 'fetch' || breadcrumb.category === 'xhr') return scrubUrl(breadcrumb)
  return breadcrumb
}

function scrubConsole(breadcrumb: Breadcrumb): Breadcrumb {
  const message = breadcrumb.message?.replace(DATABASE_NAME, DATABASE_NAME_PREFIX)
  if (message === breadcrumb.message) return breadcrumb
  // The arguments repeat the message, name included.
  return { ...breadcrumb, message, data: { ...breadcrumb.data, arguments: undefined } }
}

/**
 * Drop the query string from a fetch or xhr breadcrumb's url, and the path of a request to a host
 * whose paths name the person's own data. Query strings carry search text and presigned-URL
 * credentials, and none of these belongs in an error report.
 */
function scrubUrl(breadcrumb: Breadcrumb): Breadcrumb {
  const url = breadcrumb.data?.url
  if (typeof url !== 'string') return breadcrumb
  const origin = PRIVATE_PATH_ORIGINS.find((candidate) => url.startsWith(candidate))
  if (origin) return { ...breadcrumb, data: { ...breadcrumb.data, url: origin } }
  if (!url.includes('?')) return breadcrumb
  return { ...breadcrumb, data: { ...breadcrumb.data, url: url.split('?', 1)[0] } }
}
