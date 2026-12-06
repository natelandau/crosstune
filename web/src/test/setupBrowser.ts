// This file loads before every browser test file. Import nothing here that pulls in
// @sentry/react, src/commands/, or another module a test file mocks: Vitest then fails
// those files with "Cannot mock ... with an import map because the browser kept its
// original URL".
import { cleanup } from '@testing-library/react'
import '@testing-library/jest-dom/vitest'
import { afterEach, beforeAll, vi } from 'vitest'
import { commands, locators, type Locator } from 'vitest/browser'
import '../app.css'
import { resetBackHistoryForTest } from '../layout/backHistory'
import { resetDestinationsForTest } from '../layout/destinations'
import { resetSelectingForTest } from '../features/selection/useScreenSelection'
import { resetStorageWarningsForTest } from '../platform/storage'
import { resetOverlayClaimsForTest } from '../ui/overlayClaim'

declare module 'vitest/browser' {
  interface BrowserCommands {
    awaitTestFrame: (url: string) => Promise<void>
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

afterEach(() => {
  // A test that times out mid-drag would otherwise leave the drag's fake clock behind.
  vi.useRealTimers()
  cleanup()
  resetOverlayClaimsForTest()
  resetSelectingForTest()
  resetDestinationsForTest()
  resetBackHistoryForTest()
  resetStorageWarningsForTest()
  sessionStorage.clear()
  localStorage.clear()
})
