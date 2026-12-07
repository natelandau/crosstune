const PRODUCTION_SITE_URL = 'https://crosstune.app'

// An unset or empty VITE_SITE_URL falls back to production; `just dev` points it at the local site.
export const resolveSiteUrl = (value: string | undefined) =>
  value?.trim().replace(/\/+$/, '') || PRODUCTION_SITE_URL

// Playwright imports this module through AuthGate, where Vite has defined no import.meta.env.
export const SITE_URL = resolveSiteUrl(import.meta.env?.VITE_SITE_URL)

export const SIGN_IN_PATH = '/'
export const SIGN_UP_PATH = '/sign-up'

export const SPLASH_LABEL = 'Loading'

export const WELCOME_REASON =
  'Free to use, no card needed. Your account syncs your tunes to your phone, iPad, Mac, and any browser.'

export const SIGN_UP_TITLE = 'Create Your Free Account'

export const WHY_ACCOUNT_LINK = 'Why do I need an account?'
export const WHY_ACCOUNT_TITLE = 'Why an account?'
export const WHY_ACCOUNT_BODY: readonly string[] = [
  'Your catalog lives on this device and works offline. Your account copies it to your other devices: an iPhone, an iPad, a Mac, or any web browser.',
  'The account is free, with no card. Only you can see your catalog. You can export it or delete it at any time.',
]
export const WHY_ACCOUNT_DONE = 'Done'
