import { act, render } from '@testing-library/react'
import { page } from 'vitest/browser'
import { expect, it, onTestFinished, vi } from 'vitest'
import { StrictMode, use, useEffect } from 'react'
import { Outlet, RouterProvider, createMemoryRouter, useLocation } from 'react-router'
import { PlaybackEngineProvider } from '../features/player/PlaybackEngineProvider'
import { PlaybackQueueProvider } from '../features/player/PlaybackQueueProvider'
import { PlayerProvider } from '../features/player/PlayerProvider'
import { RecordStateProvider } from '../features/capture/RecordState'
import { APPEARANCE } from '../features/settings/settingsCopy'
import { ACCOUNT_BUTTON, RECORD_LABEL, TAB_BAR } from '../layout/tabs'
import { STATS_TITLE } from '../features/stats/copy'
import { TUNE } from '../features/tune/tunePageCopy'
import { openTestDb } from '../test/db'
import { dataProviders } from '../test/providers'
import { tuneRow, userTuneRow } from '../test/rows'
import { renderApp } from '../test/renderApp'
import { TunerMicContext } from '../features/tuner/useTuner'
import { fakeTunerMic } from '../test/fakeTunerMic'
import { ConfirmProvider } from '../ui/Confirm'
import { ToastProvider } from '../ui/Toast'
import { NOT_FOUND_TITLE, OPEN_CATALOG } from './NotFoundPage'
import { createAppRouter, type AppRouter } from './router'
import { routes } from './routes'
import { useDestination } from '../layout/useDestination'
import { AppRouterContext } from '../layout/appRouterContext'
import { usePageShown } from './usePageShown'
import { destination, type Destination, readStored, rememberLocation } from '../layout/destinations'
import { readStoredBackHistory, reloadBackHistoryForTest } from '../layout/backHistory'

// Settings reads who is signed in, and the tests mount no Clerk.
vi.mock('@clerk/react', () => import('../fixture/clerkStub'))

const SETTINGS = destination('settings')

const probe: { dest?: ReturnType<typeof useDestination> } = {}

/**
 * Holds React's commit of any address under `prefix` until `release`, so a test can act while
 * the router has moved on and the screen still shows where it was, as on a slow phone.
 */
const hold: { prefix?: string; until?: Promise<void>; release?: () => void } = {}

function holdRender(prefix: string) {
  let release = () => {}
  const until = new Promise<void>((resolve) => (release = resolve))
  Object.assign(hold, { prefix, until, release })
  onTestFinished(() => {
    hold.release?.()
    Object.assign(hold, { prefix: undefined, until: undefined, release: undefined })
  })
}

function Hold() {
  const { pathname } = useLocation()
  if (hold.prefix && hold.until && pathname.startsWith(hold.prefix)) use(hold.until)
  return null
}

function Probe() {
  const destination = useDestination()
  useEffect(() => {
    probe.dest = destination
    return () => void (probe.dest = undefined)
  }, [destination])
  return (
    <>
      <span data-testid="navigation-probe" hidden />
      <Hold />
      <Outlet />
    </>
  )
}

const AT = '2026-01-01T00:00:00.000Z'
const LIST_NAME = 'Tuesday jam'

/** A database holding the tunes and the list the paths here name, since a page leaves once
 * what it shows is gone. */
async function seededDb() {
  const db = openTestDb()
  for (const id of ['t1', 't2']) {
    await db.tunes.put(tuneRow(id, `Tune ${id}`))
    await db.user_tunes.put(userTuneRow(`u-${id}`, id))
  }
  await db.lists.put({
    id: 'l1',
    created_at: AT,
    updated_at: AT,
    deleted_at: null,
    server_seq: 0,
    name: LIST_NAME,
    position: 0,
  })
  return db
}

/** The app's routes under a probe that exposes `useDestination` to the test. */
async function mount(
  path: string | string[],
  beforeRender?: (router: AppRouter) => void,
): Promise<AppRouter> {
  const initialEntries = typeof path === 'string' ? [path] : path
  const router = createMemoryRouter([{ element: <Probe />, children: routes }], {
    initialEntries,
    initialIndex: initialEntries.length - 1,
  })
  onTestFinished(() => router.dispose())
  beforeRender?.(router)
  // The catalog route reads the catalog and asks before a delete, a list reports through the
  // toast, a tune's page plays its recordings, and the lists screen plays a list, so the routes
  // need a database, somewhere to ask, a toast, a player, list playback, and the recorder.
  const Data = dataProviders({ db: await seededDb() })
  // Awaited, since a tune's page suspends until its title reads.
  await act(async () => {
    render(
      <Data>
        <ConfirmProvider>
          <ToastProvider>
            <PlaybackEngineProvider>
              <PlayerProvider>
                <PlaybackQueueProvider>
                  <RecordStateProvider>
                    <AppRouterContext value={router}>
                      <RouterProvider router={router} />
                    </AppRouterContext>
                  </RecordStateProvider>
                </PlaybackQueueProvider>
              </PlayerProvider>
            </PlaybackEngineProvider>
          </ToastProvider>
        </ConfirmProvider>
      </Data>,
    )
  })
  // The first commit can take longer than a poll waits, so wait on the probe's element first.
  await expect.element(page.getByTestId('navigation-probe')).toBeInTheDocument()
  await expect.poll(() => probe.dest).toBeDefined()
  return router
}

const at = (router: AppRouter) => () => router.state.location.pathname
const go = (to: Destination) => act(() => probe.dest?.go(to))

it('returns to where a destination last was, then to its root', async () => {
  const router = await mount('/catalog/t1')
  await expect.element(page.getByRole('main', { name: TUNE })).toBeVisible()
  await go('lists')
  await expect.poll(at(router)).toBe('/lists')
  // The router moves before React commits the screen that follows it.
  await expect.poll(() => probe.dest?.current).toBe('lists')
  await go('catalog')
  await expect.poll(at(router)).toBe('/catalog/t1')
  await go('catalog')
  await expect.poll(at(router)).toBe('/catalog')
})

it('a second tap on a destination opens its root before the first tap has rendered', async () => {
  const router = await mount('/settings/appearance')
  await expect.element(page.getByRole('main', { name: APPEARANCE })).toBeVisible()
  await router.navigate('/catalog/t1')
  await expect.element(page.getByRole('main', { name: TUNE })).toBeVisible()
  holdRender('/settings')
  // Both taps read the destination the screen still shows, as a double tap on the bar does.
  const { go: tap } = probe.dest!
  await act(async () => {
    tap('settings')
    await expect.poll(at(router)).toBe('/settings/appearance')
    tap('settings')
  })
  await expect.poll(at(router)).toBe('/settings')
  await act(async () => hold.release?.())
  await expect.element(page.getByRole('main', { name: SETTINGS.label })).toBeVisible()
})

it('a quick switch back keeps the place the screen still shows', async () => {
  // The address reaches Settings only once its code has loaded, and the held screen shows nothing
  // to wait for, so the code loads first.
  await import('../features/settings/SettingsLayout')
  const router = await mount('/catalog/t1')
  await expect.element(page.getByRole('main', { name: TUNE })).toBeVisible()
  holdRender('/settings')
  const { go: tap } = probe.dest!
  await act(async () => {
    tap('settings')
    await expect.poll(at(router)).toBe('/settings')
    tap('catalog')
  })
  await expect.poll(at(router)).toBe('/catalog/t1')
  await act(async () => hold.release?.())
  await expect.element(page.getByRole('main', { name: TUNE })).toBeVisible()
})

it('a second tap lands on the root while the first tap is still loading', async () => {
  let release = () => {}
  const loading = new Promise<null>((resolve) => (release = () => resolve(null)))
  onTestFinished(() => release())
  const router = createMemoryRouter(
    [
      {
        element: <Probe />,
        children: [
          { path: '/catalog', element: <p>catalog</p> },
          { path: '/settings', element: <p>settings</p> },
          // A page whose data is still on its way, so the router holds the tap as pending.
          { path: '/settings/:page', loader: () => loading, element: <p>page</p> },
        ],
      },
    ],
    { initialEntries: ['/catalog'] },
  )
  onTestFinished(() => router.dispose())
  rememberLocation('settings', '/settings/appearance')
  render(
    <AppRouterContext value={router}>
      <RouterProvider router={router} />
    </AppRouterContext>,
  )
  await expect.poll(() => probe.dest?.current).toBe('catalog')
  const { go: tap } = probe.dest!
  await act(async () => {
    tap('settings')
    await expect.poll(() => router.state.navigation.location?.pathname).toBe('/settings/appearance')
    expect(router.state.location.pathname).toBe('/catalog')
    tap('settings')
  })
  await expect.poll(at(router)).toBe('/settings')
  release()
  await expect.element(page.getByText('settings', { exact: true })).toBeVisible()
})

/**
 * Waits for a page. Some load on first visit, and the address changes only once they have, so a
 * test waits for the page before it reads the address.
 */
const mainShown = (name: string) =>
  expect.element(page.getByRole('main', { name, exact: true })).toBeVisible()

it('the account button opens Settings and Back returns to the last tab', async () => {
  const { router } = await renderApp({ path: '/lists', db: await seededDb() })
  const LISTS = destination('lists')
  await page
    .getByRole('main', { name: LISTS.label, exact: true })
    .getByRole('link', { name: ACCOUNT_BUTTON, exact: true })
    .click()
  await mainShown(SETTINGS.label)
  await expect.poll(at(router)).toBe(SETTINGS.root)
  await page
    .getByRole('main', { name: SETTINGS.label, exact: true })
    .getByRole('link', { name: LISTS.label, exact: true })
    .click()
  await expect.poll(at(router)).toBe(LISTS.root)
})

it('the account button reopens Settings where it was left, and Back still reaches the tab', async () => {
  const { router } = await renderApp({ path: '/lists', db: await seededDb() })
  const LISTS = destination('lists')
  const main = (name: string) => page.getByRole('main', { name, exact: true })
  const account = () => main(LISTS.label).getByRole('link', { name: ACCOUNT_BUTTON, exact: true })
  await account().click()
  await mainShown(SETTINGS.label)
  await expect.poll(at(router)).toBe(SETTINGS.root)
  await main(SETTINGS.label)
    .getByRole('row', { name: new RegExp(`^${APPEARANCE}(,|$)`) })
    .click()
  await expect.poll(at(router)).toBe('/settings/appearance')
  await page
    .getByRole('navigation', { name: TAB_BAR })
    .getByRole('link', { name: LISTS.label, exact: true })
    .click()
  await expect.poll(at(router)).toBe(LISTS.root)
  await account().click()
  await mainShown(APPEARANCE)
  await expect.poll(at(router)).toBe('/settings/appearance')
  await main(APPEARANCE).getByRole('link', { name: SETTINGS.label, exact: true }).click()
  await expect.poll(at(router)).toBe(SETTINGS.root)
  await main(SETTINGS.label).getByRole('link', { name: LISTS.label, exact: true }).click()
  await expect.poll(at(router)).toBe(LISTS.root)
})

it('Back from Settings opened on the tuner returns to the tuner', async () => {
  const { router } = await renderApp({
    path: '/tuner',
    db: await seededDb(),
    wrap: (app) => (
      <TunerMicContext.Provider value={fakeTunerMic().deps}>{app}</TunerMicContext.Provider>
    ),
  })
  const TUNER = destination('tuner')
  await page
    .getByRole('main', { name: TUNER.label, exact: true })
    .getByRole('link', { name: ACCOUNT_BUTTON, exact: true })
    .click()
  await mainShown(SETTINGS.label)
  await expect.poll(at(router)).toBe(SETTINGS.root)
  await page
    .getByRole('main', { name: SETTINGS.label, exact: true })
    .getByRole('link', { name: TUNER.label, exact: true })
    .click()
  await expect.poll(at(router)).toBe(TUNER.root)
})

it('a refresh on /settings goes Back to the catalog', async () => {
  const { router } = await renderApp({ path: SETTINGS.root, db: await seededDb() })
  const CATALOG = destination('catalog')
  await page
    .getByRole('main', { name: SETTINGS.label, exact: true })
    .getByRole('link', { name: CATALOG.label, exact: true })
    .click()
  await expect.poll(at(router)).toBe(CATALOG.root)
})

it('opens the root of a destination never visited', async () => {
  const router = await mount('/catalog')
  await go('recordings')
  await expect.poll(at(router)).toBe('/recordings')
})

it('root always opens the destination root', async () => {
  const router = await mount('/lists/l1')
  await expect.element(page.getByRole('main', { name: LIST_NAME })).toBeVisible()
  await act(() => probe.dest?.root('lists'))
  await expect.poll(at(router)).toBe('/lists')
})

it('keeps the place across a reload', async () => {
  const first = await mount('/settings/stats')
  await expect.element(page.getByRole('main', { name: STATS_TITLE })).toBeVisible()
  await first.navigate('/lists')
  await expect.poll(at(first)).toBe('/lists')
  // A reload re-reads sessionStorage; the stored value must be what the map held.
  await expect
    .poll(() => JSON.parse(sessionStorage.getItem('crosstune.destinations') ?? '{}'))
    .toMatchObject({ settings: '/settings/stats' })
})

it('walks back to the parent after a reload when a gone tune leaves', async () => {
  const router = await mount(['/catalog', '/catalog/gone'], (router) => {
    // The back history this session wrote before the reload, read back as a reload does.
    sessionStorage.setItem(
      'crosstune.backHistory',
      JSON.stringify([[router.state.location.key, '/catalog']]),
    )
    reloadBackHistoryForTest()
  })
  await expect.poll(at(router)).toBe('/catalog')
  expect(router.state.historyAction).toBe('POP')
})

it('mirrors each pushed entry to the session, and drops a malformed mirror', async () => {
  const router = await mount('/catalog')
  await router.navigate('/catalog/t1')
  await expect.poll(at(router)).toBe('/catalog/t1')
  await expect.poll(() => readStoredBackHistory().get(router.state.location.key)).toBe('/catalog')
  sessionStorage.setItem('crosstune.backHistory', JSON.stringify([['k', 1], 'x', ['a', 'b']]))
  expect([...readStoredBackHistory()]).toEqual([['a', 'b']])
  sessionStorage.setItem('crosstune.backHistory', '{not json')
  expect(readStoredBackHistory().size).toBe(0)
})

it('reports the destination of the current path', async () => {
  await mount('/recordings/t1')
  await expect.poll(() => probe.dest?.current).toBe('recordings')
})

it('Back from a tune opened in a list returns to the list', async () => {
  const router = await mount('/lists/l1')
  await router.navigate('/lists/l1/tunes/t1')
  await expect.element(page.getByRole('main', { name: TUNE })).toBeVisible()
  await router.navigate(-1)
  await expect.poll(at(router)).toBe('/lists/l1')
})

it('mounts the app on its first entry, settled, without moving history', async () => {
  const { router } = await renderApp({ path: '/catalog', db: await seededDb() })
  expect(router.state.initialized).toBe(true)
  expect(router.state.historyAction).toBe('POP')
  expect(router.state.location.key).toBe('default')
})

it('redirects /tunes/:id to the tune home path in place', async () => {
  const app = await renderApp({ path: '/tunes/t1', db: await seededDb() })
  await expect.element(page.getByRole('main', { name: TUNE })).toBeVisible()
  await expect.poll(at(app.router)).toBe('/catalog/t1')
  expect(app.router.state.historyAction).toBe('REPLACE')
})

it.each(['/songs/t1', '/lists/l1/songs/t1', '/nowhere'])(
  'shows the not-found page at %s, inside the shell',
  async (path) => {
    const { router } = await renderApp({ path, db: await seededDb() })
    await expect
      .element(page.getByRole('heading', { name: NOT_FOUND_TITLE, level: 1 }))
      .toBeVisible()
    await expect.element(page.getByRole('main', { name: NOT_FOUND_TITLE })).toBeVisible()
    await expect.element(page.getByRole('button', { name: RECORD_LABEL })).toBeVisible()
    expect(router.state.location.pathname).toBe(path)
  },
)

it("never remembers a not-found address as a destination's place", async () => {
  const router = await mount('/lists/l1/songs/t1')
  await go('catalog')
  await expect.poll(at(router)).toBe('/catalog')
  await go('lists')
  await expect.poll(at(router)).toBe('/lists')
})

it('opens the catalog from the not-found page', async () => {
  const { router } = await renderApp({ path: '/songs/t1', db: await seededDb() })
  await page.getByRole('button', { name: OPEN_CATALOG }).click()
  await expect.poll(at(router)).toBe('/catalog')
})

it('redirects / to the catalog in place', async () => {
  const router = await mount('/')
  await expect.poll(at(router)).toBe('/catalog')
  expect(router.state.historyAction).toBe('REPLACE')
})

it.each([
  ['/settings', SETTINGS.label],
  ['/settings/appearance', APPEARANCE],
])('renders %s', async (path, name) => {
  await renderApp({ path, db: await seededDb() })
  await expect.element(page.getByRole('main', { name })).toBeVisible()
})

it('sends an unknown settings page to Settings', async () => {
  const { router } = await renderApp({ path: '/settings/nope', db: await seededDb() })
  await expect.poll(at(router)).toBe(SETTINGS.root)
  expect(router.state.historyAction).toBe('REPLACE')
})

it('keeps a stored place that carries a query or hash, and drops the rest', () => {
  sessionStorage.setItem(
    'crosstune.destinations',
    JSON.stringify({
      catalog: '/catalog?status=known',
      lists: '/catalog/t1',
      recordings: '/recordings/t1#top',
      settings: 'nope',
    }),
  )
  expect(readStored()).toEqual({
    catalog: '/catalog?status=known',
    recordings: '/recordings/t1#top',
  })
  sessionStorage.setItem('crosstune.destinations', '{not json')
  expect(readStored()).toEqual({})
})

function Shown({ onShown }: { onShown: () => void }) {
  usePageShown(onShown)
  return <main aria-label="Shown" />
}

it('usePageShown fires once on mount and again on return, not while a child is open', async () => {
  let calls = 0
  const router = createMemoryRouter(
    [
      {
        path: '/a',
        element: (
          <>
            <Shown onShown={() => calls++} />
            <Outlet />
          </>
        ),
        children: [{ path: 'child', element: <p>child</p> }],
      },
      { path: '/b', element: <p>b</p> },
    ],
    { initialEntries: ['/a'] },
  )
  onTestFinished(() => router.dispose())
  render(<RouterProvider router={router} />)
  await expect.poll(() => calls).toBe(1)
  await router.navigate('/a/child')
  await expect.element(page.getByText('child')).toBeVisible()
  expect(calls).toBe(1)
  await router.navigate(-1)
  await expect.poll(() => calls).toBe(2)
  await router.navigate('/b')
  await expect.element(page.getByText('b', { exact: true })).toBeVisible()
  await router.navigate(-1)
  await expect.poll(() => calls).toBe(3)
})

it('usePageShown fires once on first mount under StrictMode', async () => {
  let calls = 0
  const router = createMemoryRouter(
    [
      {
        path: '/a',
        element: (
          <>
            <Shown onShown={() => calls++} />
            <Outlet />
          </>
        ),
        children: [{ path: 'child', element: <p>child</p> }],
      },
    ],
    { initialEntries: ['/a'] },
  )
  onTestFinished(() => router.dispose())
  render(
    <StrictMode>
      <RouterProvider router={router} />
    </StrictMode>,
  )
  await expect.poll(() => calls).toBeGreaterThan(0)
  await router.navigate('/a/child')
  await expect.element(page.getByText('child')).toBeVisible()
  expect(calls).toBe(1)
})

it('usePageShown treats a trailing slash as the same location', async () => {
  let calls = 0
  const router = createMemoryRouter(
    [
      { path: '/a', element: <Shown onShown={() => calls++} /> },
      { path: '/b', element: <p>b</p> },
    ],
    { initialEntries: ['/a/'] },
  )
  onTestFinished(() => router.dispose())
  render(<RouterProvider router={router} />)
  await expect.poll(() => calls).toBe(1)
})

it('reads its place from the root of the address bar', () => {
  const before = location.href
  history.replaceState(null, '', '/catalog')
  onTestFinished(() => history.replaceState(null, '', before))
  const router = createAppRouter()
  onTestFinished(() => router.dispose())
  expect(router.state.errors).toBeNull()
  expect(router.state.matches.at(-1)?.pathname).toBe('/catalog')
})
