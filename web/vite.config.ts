import { readFileSync } from 'node:fs'
import optimizeLocales from '@react-aria/optimize-locales-plugin'
import { sentryVitePlugin } from '@sentry/bundler-plugins/vite'
import tailwindcss from '@tailwindcss/vite'
import react from '@vitejs/plugin-react'
import { defineConfig, loadEnv } from 'vite'
import { VitePWA } from 'vite-plugin-pwa'
import { recordModules } from './licenses/licenseFile.ts'
import { writeLicenseFile } from './licenses/webLicenses.ts'
import { pwaOptions, PURCHASES_CHUNK, requirePurchasesChunk } from './pwa.config.ts'

const pkg = JSON.parse(readFileSync(new URL('./package.json', import.meta.url), 'utf8')) as {
  version: string
}

// Same-origin in dev and preview so the API needs no CORS locally, and so a browser
// reaching the dev server through a proxy (Tailscale Serve) can also reach local storage:
// changeOrigin restores the Host a presigned URL was signed for. The end-to-end suite
// overrides the API target, because it serves its own API on a database it is free to
// reset; its storage is a separate bucket on the same RustFS, so that target never moves.
const devProxy = (env: Record<string, string>) => ({
  '/v1': { target: env.LOCAL_API_PROXY_TARGET || 'http://localhost:8000', changeOrigin: true },
  '/storage': {
    target: 'http://localhost:9000',
    changeOrigin: true,
    rewrite: (path: string) => path.replace(/^\/storage/, ''),
  },
})

// Node resolves localhost to ::1 first on macOS, which would leave nothing on
// 127.0.0.1 for a proxy such as Tailscale Serve, which only targets IPv4.
const host = '127.0.0.1'

// Vite answers only to localhost and IP addresses unless a hostname is listed
// here, so a proxy such as Tailscale Serve needs its hostname allowed.
const allowedHosts = (env: Record<string, string>) =>
  (env.LOCAL_ALLOWED_HOSTS ?? '')
    .split(',')
    .map((entry) => entry.trim())
    .filter(Boolean)

// Only the production build sets the token (scripts/hosted-build.sh). Its source maps go to
// Sentry and are deleted from the build, so the site never serves them. The environment check
// keeps a token left in a developer's shell from uploading a local build under the release.
const uploadsSourceMaps = (env: Record<string, string>) =>
  Boolean(env.SENTRY_AUTH_TOKEN) && env.VITE_SENTRY_ENVIRONMENT === 'production'

const sentrySourceMaps = (env: Record<string, string>) =>
  uploadsSourceMaps(env)
    ? [
        sentryVitePlugin({
          org: 'crosstune',
          project: 'crosstune-web',
          authToken: env.SENTRY_AUTH_TOKEN,
          release: { name: pkg.version },
          sourcemaps: { filesToDeleteAfterUpload: ['./dist/**/*.map'] },
          telemetry: false,
          // A failed upload logs a warning instead of failing the build, so Sentry never blocks
          // a release.
          errorHandler: (error) => {
            console.warn(`Sentry source map upload failed: ${error.message}`)
          },
        }),
      ]
    : []

export default defineConfig(({ mode }) => {
  // An empty prefix takes the process environment too, which is how a recipe hands the
  // end-to-end suite's API origin down to the preview server Playwright starts.
  const env = loadEnv(mode, process.cwd(), '')
  const proxy = devProxy(env)
  const hosts = allowedHosts(env)
  // The modules of the app, its workers, and its service worker, for the license file.
  const bundledModules = new Set<string>()
  return {
    plugins: [
      // The app's copy is English only, so react-aria's built-in labels stay English too.
      optimizeLocales.vite({ locales: ['en-US'] }),
      react(),
      tailwindcss(),
      VitePWA({
        ...pwaOptions,
        injectManifest: {
          ...pwaOptions.injectManifest,
          buildPlugins: { vite: [recordModules(bundledModules)] },
        },
      }),
      requirePurchasesChunk(),
      recordModules(bundledModules),
      writeLicenseFile(bundledModules),
      // Last, as Sentry requires, so it sees the final bundle.
      ...sentrySourceMaps(env),
    ],
    worker: { plugins: () => [recordModules(bundledModules)] },
    build: {
      // Hidden: the bundle names no map, so a browser never asks for one.
      sourcemap: uploadsSourceMaps(env) ? 'hidden' : false,
      // A fixed name, so the precache can leave the purchase library out. Only the name: a
      // codeSplitting group would also change how every other chunk splits.
      rolldownOptions: {
        output: {
          chunkFileNames: ({ facadeModuleId }) =>
            facadeModuleId && /node_modules[\\/]@revenuecat[\\/]/.test(facadeModuleId)
              ? `assets/${PURCHASES_CHUNK}-[hash].js`
              : 'assets/[name]-[hash].js',
        },
      },
    },
    define: { __APP_VERSION__: JSON.stringify(pkg.version) },
    // A dev server that drifted off 5173 would lose the Clerk origin and the Apple app's
    // storage origin, so a taken port is an error instead.
    server: { host, port: 5173, strictPort: true, proxy, allowedHosts: hosts },
    preview: { host, port: 4173, proxy, allowedHosts: hosts },
  }
})
