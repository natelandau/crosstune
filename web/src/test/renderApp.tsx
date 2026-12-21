import { render, type RenderResult } from '@testing-library/react'
import type { ReactElement } from 'react'
import { expect, onTestFinished, vi } from 'vitest'
import { page } from 'vitest/browser'
import type { Store } from '../billing/store'
import type { CrosstuneDb } from '../db/schema'
import type { PlaybackEngine } from '../features/player/playbackEngine'
import type { Player } from '../features/player/usePlayer'
import type { SyncEngine } from '../sync/types'
import { dataProviders, fakeEngine } from './providers'
import { App } from '../app/App'
import { createAppRouter, type AppRouter } from '../app/router'
import type { ShortcutSheetLauncher } from '../features/keyboard/shortcutSheetLauncher'
import type { Density } from '../platform/density'
import type { TuneFormLauncher } from '../features/tune/formLauncher'
import type { AndroidBackForTest } from './androidBack'
import { stampAxes } from './render'

interface RenderAppOptions {
  path: string
  db: CrosstuneDb
  density?: Density
  frame?: { width: number; height: number }
  sync?: Partial<SyncEngine>
  /** Runs the router on the page's own history and address, for a test of the browser's Back. */
  browserHistory?: boolean
  /** Wraps the app, such as in a provider a test replaces. */
  wrap?: (app: ReactElement) => ReactElement
  /** Replaces the tune form. */
  launcher?: TuneFormLauncher
  /** Replaces the player. */
  player?: Player
  /** Replaces the playback engine. */
  playbackEngine?: PlaybackEngine
  /** Hears back as Android does, from `useAndroidBackForTest`. */
  android?: AndroidBackForTest
  /** Replaces the shortcut sheet. */
  shortcutSheet?: ShortcutSheetLauncher
  /** Replaces the web store; null by default, so no test reaches RevenueCat. */
  store?: Store | null
}

const PHONE = { width: 390, height: 844 }

/**
 * Mounts the whole app at a path, with a signed-in session and a memory router, unless
 * `browserHistory` asks for the page's. It resolves
 * once the router has settled its first navigation, so a test never races the router's start.
 */
export async function renderApp({
  path,
  db,
  density = 'pointer',
  frame = PHONE,
  sync,
  browserHistory = false,
  wrap = (app) => app,
  launcher,
  player,
  playbackEngine,
  android,
  shortcutSheet,
  store = null,
}: RenderAppOptions): Promise<RenderResult & { router: AppRouter }> {
  await page.viewport(frame.width, frame.height)
  onTestFinished(() => page.viewport(PHONE.width, PHONE.height))
  stampAxes({ density })
  // A browser that keeps storage shows no storage warning, which would push every screen down.
  vi.spyOn(navigator.storage, 'persisted').mockResolvedValue(true)
  if (browserHistory) {
    const address = window.location.href
    window.history.pushState(null, '', path)
    onTestFinished(() => window.history.pushState(null, '', address))
  }
  const router = createAppRouter(browserHistory ? {} : { initialEntries: [path] })
  const result = render(
    wrap(
      <App
        router={router}
        tuneFormLauncher={launcher}
        player={player}
        playbackEngine={playbackEngine}
        backAdapter={android?.adapterFor(router)}
        shortcutSheet={shortcutSheet}
        store={store}
      />,
    ),
    {
      wrapper: dataProviders({ db, engine: fakeEngine(sync) }),
    },
  )
  onTestFinished(() => router.dispose())
  if (!router.state.initialized) {
    await new Promise<void>((resolve) => {
      const unsubscribe = router.subscribe((state) => {
        if (!state.initialized) return
        unsubscribe()
        resolve()
      })
    })
  }
  // The router commits its first render in a transition, and a lazy route can hold it, so a
  // test that types before the shell mounts would press keys no shortcut hears yet.
  await expect.element(page.getByRole('navigation').first()).toBeInTheDocument()
  return Object.assign(result, { router })
}
