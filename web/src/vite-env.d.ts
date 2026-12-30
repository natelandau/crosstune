/// <reference types="vite/client" />
/// <reference types="vite-plugin-pwa/client" />

declare const __APP_VERSION__: string

interface ImportMetaEnv {
  readonly VITE_CLERK_PUBLISHABLE_KEY: string
  readonly VITE_POSTHOG_KEY?: string
  readonly VITE_SENTRY_DSN?: string
  readonly VITE_SENTRY_ENVIRONMENT?: string
  readonly VITE_API_ORIGIN?: string
  readonly VITE_SITE_URL?: string
  readonly VITE_REVENUECAT_WEB_KEY?: string
  readonly VITE_STRIPE_PORTAL_URL?: string
  readonly VITE_GOOGLE_CLIENT_ID?: string
  readonly VITE_GOOGLE_PICKER_KEY?: string
  readonly VITE_GOOGLE_PROJECT_NUMBER?: string
}
