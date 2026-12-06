import { playwright } from '@vitest/browser-playwright'
import { fileURLToPath } from 'node:url'
import { searchForWorkspaceRoot } from 'vite'
import { configDefaults, defineConfig, mergeConfig } from 'vitest/config'
import type { BrowserCommand } from 'vitest/node'
import viteConfig from './vite.config.ts'

// Chromium tests share a CI runner's few cores with Vite and each other, so a race the code
// does not have can still fail one there. A retry keeps that from failing the run, and the
// github-actions reporter lists every test that needed one in the job summary, so each stays
// visible until it is fixed. Locally a failure is never retried.
const browserRetry = process.env.CI ? 2 : 0

// The test recipes name a JUnit report file so gate-cache can record each test's result. The
// defaults stay first, since Vitest picks them for the environment, such as GitHub Actions.
const junitReport = process.env.JUNIT_REPORT

// Answer the requests matching a URL pattern with an empty 204 for as long as a test holds the
// stub, and count the requests answered, so a test can use a third-party URL, such as an
// autoplaying audio file, without downloading it.
const stubbed = new Map<string, number>()
const stubRequests: BrowserCommand<[pattern: string]> = async (context, pattern) => {
  stubbed.set(pattern, 0)
  await context.page.route(pattern, async (route) => {
    stubbed.set(pattern, (stubbed.get(pattern) ?? 0) + 1)
    await route.fulfill({ status: 204 })
  })
}
const stubbedRequests: BrowserCommand<[pattern: string]> = (_context, pattern) =>
  stubbed.get(pattern) ?? 0
const unstubRequests: BrowserCommand<[pattern: string]> = async (context, pattern) => {
  stubbed.delete(pattern)
  await context.page.unroute(pattern)
}
// Vitest's Playwright provider finds a file's iframe by name in Playwright's frame list, which
// learns of the next file's iframe only from CDP events. The file's first click or key press
// reaches Vitest over its own socket and can arrive before those events, so it lands on the
// previous file's removed iframe and fails with "Frame was detached". A round trip on the
// page's CDP session delivers the pending frame events.
const awaitTestFrame: BrowserCommand<[url: string]> = async ({ page }, url) => {
  while (page.frame('vitest-iframe')?.url() !== url) await page.mainFrame().evaluate(() => 0)
}
const commands = { stubRequests, stubbedRequests, unstubRequests, awaitTestFrame }

// Each browser project runs headless at the phone viewport, in Chromium unless it names
// another, which also replaces the Chromium-only provider. A fresh object each, because Vitest
// names each project's instances in place.
const browserBase = () => ({
  enabled: true,
  headless: true,
  // A test that reaches the real getUserMedia makes Chromium open the computer's microphone,
  // which can block its audio service for the rest of the run. Every later AudioContext then
  // waits out the renderer's 10 s audio device timeout. Fake capture devices keep the run off
  // the hardware.
  provider: playwright({ launchOptions: { args: ['--use-fake-device-for-media-stream'] } }),
  commands,
  instances: [{ browser: 'chromium' as const }],
  viewport: { width: 390, height: 844 },
})

// Logic runs under jsdom. Anything that measures layout, paints, or drives real input runs in a
// browser, since jsdom does neither.
export default defineConfig((env) =>
  mergeConfig(
    viteConfig(env),
    defineConfig({
      // React Aria's virtualizer renders every row under a test environment unless this is set,
      // and a browser has no `process` to hold it. It applies to every test project, so a jsdom
      // test of a virtualized list sees no rows: measure such a list in a browser project.
      define: { 'process.env.VIRT_ON': '"1"' },
      // Prebundled up front so a browser project whose optimizer cache predates the import never
      // meets it mid-run, which reloads the page and fails the file.
      optimizeDeps: { include: ['react-aria'] },
      // The dev server's strict port would reach each browser project's server, so a second
      // run in the same checkout would fail instead of taking the next port.
      // The export tests read the golden fixture the Apple tests share, at the repository root.
      server: {
        strictPort: false,
        fs: {
          allow: [
            searchForWorkspaceRoot(process.cwd()),
            fileURLToPath(new URL('../fixtures', import.meta.url)),
          ],
        },
      },
      test: {
        reporters: junitReport ? [...configDefaults.reporters, 'junit'] : configDefaults.reporters,
        outputFile: junitReport ? { junit: junitReport } : undefined,
        restoreMocks: true,
        mockReset: true,
        // Node re-reads TZ per Date/Intl call, so this makes a test that formats a date
        // through the runtime's default zone read the same everywhere this suite runs. Locale
        // has no equivalent pin: Node resolves ICU's default locale once at process start, so a
        // LANG set here arrives too late to change it. A date-formatting test that cares about
        // locale relies on Node's own built-in default (en-US-like), not on anything pinned.
        env: { TZ: 'UTC' },
        coverage: {
          provider: 'v8',
          include: ['src/**/*.{ts,tsx}', 'worker/**/*.ts'],
          exclude: ['**/*.test.{ts,tsx}', 'src/test/**', 'src/**/*.d.ts'],
          reportsDirectory: '.cache/coverage',
          // No html reporter: ESLint lints `.cache/`, and the report's generated scripts fail it.
          reporter: [['text', { skipFull: true }], 'lcovonly'],
          // Just under the measured coverage, so merging or removing tests cannot lower it unseen.
          // A CI shard sees only its share of the files, so only the merged report is held to it.
          thresholds: process.env.COVERAGE_SHARD
            ? undefined
            : { statements: 93, branches: 88, functions: 92, lines: 95 },
        },
        projects: [
          {
            extends: true,
            test: {
              name: 'unit',
              environment: 'jsdom',
              setupFiles: ['./src/test/setup.ts'],
              include: [
                'src/**/*.test.{ts,tsx}',
                'worker/**/*.test.ts',
                'scripts/**/*.test.ts',
                'brand.test.ts',
                'pwa.test.ts',
                'headers.test.ts',
              ],
              exclude: [
                '**/node_modules/**',
                'src/**/*.browser.test.tsx',
                'src/**/*.visual.test.tsx',
              ],
            },
          },
          // Screenshots of the component library, compared with baselines made in CI's
          // Playwright image on CI's platform, since font rendering differs by OS and CPU.
          // `just web::test-visual` runs them there; a run on a Mac would fail every image.
          {
            extends: true,
            test: {
              name: 'visual',
              include: ['src/**/*.visual.test.tsx'],
              setupFiles: ['./src/test/setupBrowser.ts'],
              browser: {
                ...browserBase(),
                expect: {
                  toMatchScreenshot: {
                    comparatorName: 'pixelmatch',
                    // A section can render one pixel row higher or lower between runs, about
                    // 0.1% of its pixels. The allowance passes that and still fails a changed
                    // label or icon.
                    comparatorOptions: { threshold: 0.1, allowedMismatchedPixelRatio: 0.003 },
                  },
                },
              },
            },
          },
          {
            extends: true,
            test: {
              name: 'browser',
              include: ['src/**/*.browser.test.tsx'],
              setupFiles: ['./src/test/setupBrowser.ts'],
              retry: browserRetry,
              browser: browserBase(),
            },
          },
          // WebKit does not focus a clicked link, so focus finds its way back to the list after
          // Back by another path there, and this run confirms the hidden list keeps its scroll
          // without a restore.
          {
            extends: true,
            test: {
              name: 'browser-webkit',
              include: ['src/layout/columns.browser.test.tsx'],
              setupFiles: ['./src/test/setupBrowser.ts'],
              retry: browserRetry,
              browser: {
                ...browserBase(),
                provider: playwright(),
                instances: [{ browser: 'webkit' as const }],
              },
            },
            // This project runs one file and rarely, so its optimizer cache falls behind the
            // app's imports; a dependency first met mid-run reloads the page and leaves the file
            // a second copy of Vitest.
            optimizeDeps: { force: true },
          },
        ],
      },
    }),
  ),
)
