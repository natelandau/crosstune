import { readFileSync } from 'node:fs'
import { join } from 'node:path'
import { afterEach, beforeEach, expect, it, vi } from 'vitest'

const registerSW = vi.fn()
const init = vi.fn()
const startAnalytics = vi.fn()
const startInstallOffer = vi.fn()
const sweepExportStaging = vi.fn(async () => {})
const checkKeptAccountsAtLaunch = vi.fn(async () => {})
vi.mock('virtual:pwa-register', () => ({ registerSW }))
vi.mock('@sentry/react', () => ({ init, breadcrumbsIntegration: vi.fn() }))
vi.mock('../usage/client', () => ({ startAnalytics }))
vi.mock('../platform/installOffer', () => ({ startInstallOffer }))
vi.mock('../features/settings/export/staging', () => ({ sweepExportStaging }))
vi.mock('../features/account/keptAccounts', () => ({ checkKeptAccountsAtLaunch }))

beforeEach(() => {
  registerSW.mockReset()
  init.mockReset()
  startAnalytics.mockReset()
  startInstallOffer.mockReset()
  sweepExportStaging.mockReset()
  checkKeptAccountsAtLaunch.mockReset()
})

afterEach(() => {
  vi.unstubAllEnvs()
  vi.unstubAllGlobals()
})

it('registers the service worker at once, listens for the install prompt, clears staged exports from closed pages, checks kept accounts, and starts error reporting when a DSN is set', async () => {
  vi.stubEnv('VITE_SENTRY_DSN', 'https://key@o1.ingest.sentry.io/1')
  const { startServices } = await import('./startServices')
  startServices()
  expect(registerSW).toHaveBeenCalledWith(expect.objectContaining({ immediate: true }))
  expect(startInstallOffer).toHaveBeenCalledOnce()
  expect(sweepExportStaging).toHaveBeenCalledOnce()
  expect(checkKeptAccountsAtLaunch).toHaveBeenCalledOnce()
  expect(init).toHaveBeenCalledOnce()
})

it('a new version waits for a screen that holds the page, then reloads', async () => {
  const reload = vi.fn()
  vi.stubGlobal('location', { ...location, reload })
  const { startServices } = await import('./startServices')
  const { holdPageReload } = await import('../platform/pageReload')
  startServices()
  const { onNeedReload } = registerSW.mock.lastCall![0]
  const release = holdPageReload()
  onNeedReload()
  expect(reload).not.toHaveBeenCalled()
  release()
  await Promise.resolve()
  expect(reload).toHaveBeenCalledOnce()
})

it('hands analytics the key only in a production build', async () => {
  vi.stubEnv('VITE_POSTHOG_KEY', 'phc_test')
  const { startServices } = await import('./startServices')
  vi.stubEnv('PROD', false)
  startServices()
  expect(startAnalytics).toHaveBeenLastCalledWith({
    key: undefined,
    fetchRegion: expect.any(Function),
  })
  vi.stubEnv('PROD', true)
  startServices()
  expect(startAnalytics).toHaveBeenLastCalledWith({
    key: 'phc_test',
    fetchRegion: expect.any(Function),
  })
})

it('runs from the entry before the app mounts', () => {
  const entry = readFileSync(join(import.meta.dirname, '../main.tsx'), 'utf8')
  const start = entry.indexOf('startServices()')
  expect(start).toBeGreaterThan(-1)
  expect(start).toBeLessThan(entry.indexOf('createRoot(element)'))
  // A missing Clerk key throws, and that throw is reported only if Sentry is already running.
  expect(start).toBeLessThan(entry.indexOf("throw new Error('VITE_CLERK_PUBLISHABLE_KEY"))
})
