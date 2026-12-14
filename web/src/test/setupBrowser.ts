// This file loads before every browser test file. Import nothing here that pulls in
// @sentry/react, src/commands/, or another module a test file mocks: Vitest then fails
// those files with "Cannot mock ... with an import map because the browser kept its
// original URL".
import { cleanup } from '@testing-library/react'
import '@testing-library/jest-dom/vitest'
import { afterEach, beforeAll, beforeEach, onTestFailed, vi } from 'vitest'
import { commands, locators, page, server, type Locator } from 'vitest/browser'
import '../app.css'
import { resetBackHistoryForTest } from '../layout/backHistory'
import { resetDestinationsForTest } from '../layout/destinations'
import { resetNowPlayingPanelForTest } from '../features/player/nowPlayingPanelState'
import { resetStorageWarningsForTest } from '../platform/storage'
import { resetOverlayClaimsForTest } from '../ui/overlayClaim'
import { resetCountedChoicesForTest } from '../ui/countedChoice'

declare module 'vitest/browser' {
  interface BrowserCommands {
    awaitTestFrame: (url: string) => Promise<void>
    movePointer: (x: number, y: number) => Promise<void>
  }
  interface LocatorSelectors {
    /**
     * Finds by a CSS selector. Use it for an element with no role or name whose text can change:
     * `page.elementLocator` may find an element by the text it holds when the locator is made.
     */
    getByCss: (selector: string) => Locator
  }
}

locators.extend({ getByCss: (selector) => `css=${selector}` })

// A click or key press before Playwright knows this file's iframe goes to the previous file's.
beforeAll(() => commands.awaitTestFrame(location.href))

/**
 * Moves the pointer to `x`, `y` in this frame and tells whether the frame saw it arrive there.
 * The move resolves only once the browser has handled it, so its event has fired by then.
 */
async function pointerLandsAt(x: number, y: number): Promise<boolean> {
  let landed = false
  const onMove = (event: PointerEvent) => {
    landed ||= event.clientX === x && event.clientY === y
  }
  window.addEventListener('pointermove', onMove, true)
  try {
    await commands.movePointer(x, y)
  } finally {
    window.removeEventListener('pointermove', onMove, true)
  }
  return landed
}

/**
 * Parks the pointer in the frame's corner, so every test starts from the same place: it stays
 * wherever the previous test left it, and the first move into a frame reports no distance, which
 * a hover that ignores still pointers skips.
 *
 * It returns only once a move lands where it was sent. WebKit on macOS takes a resize into its
 * input mapping some time after the resize returns, and until then a click lands at the wrong
 * point, often outside the frame, and the test waits for a page that never opens. Each try moves
 * to a second point first, since a move to where the pointer already is fires no event.
 */
async function parkPointer() {
  for (;;) {
    await pointerLandsAt(2, 2)
    if (await pointerLandsAt(1, 1)) return
  }
}

beforeEach(parkPointer)

// A test that passes on a retry prints nothing of the attempt that failed, so a flaky test's
// cause never reaches the CI log. Retries run only in CI, where this prints each failed attempt.
beforeEach(() =>
  onTestFailed(({ task }) => {
    const retries = typeof task.retry === 'number' ? task.retry : (task.retry?.count ?? 0)
    if (retries === 0) return
    for (const error of task.result?.errors ?? []) {
      console.error(
        `Failed attempt ${(task.result?.retryCount ?? 0) + 1} of "${task.fullTestName}":`,
        [error.stack ?? `${error.name}: ${error.message}`, error.diff].filter(Boolean).join('\n'),
      )
    }
  }),
)

// Every WebKit resize, at a test's start, end, or middle, returns only once input lands where it
// is sent. Only WebKit maps input late, so a Chromium test keeps a pointer it placed before a resize.
if (server.browser === 'webkit') {
  const resize = page.viewport.bind(page)
  page.viewport = async (width, height) => {
    await resize(width, height)
    await parkPointer()
  }
}

afterEach(() => {
  // A test that times out mid-drag would otherwise leave the drag's fake clock behind.
  vi.useRealTimers()
  cleanup()
  resetOverlayClaimsForTest()
  resetCountedChoicesForTest()
  resetDestinationsForTest()
  resetBackHistoryForTest()
  resetStorageWarningsForTest()
  resetNowPlayingPanelForTest()
  sessionStorage.clear()
  localStorage.clear()
})
