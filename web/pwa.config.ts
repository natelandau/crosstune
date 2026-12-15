import type { Plugin } from 'vite'
import type { VitePWAOptions } from 'vite-plugin-pwa'

/** The build's name for RevenueCat's file, which the precache leaves out. */
export const PURCHASES_CHUNK = 'revenuecat'

/**
 * Fail a build in which the purchase library has no file of its own. Without that name, the
 * precache would hold the library again and nothing else would fail.
 */
export function requirePurchasesChunk(): Plugin {
  return {
    name: 'require-purchases-chunk',
    apply: 'build',
    generateBundle(_options, bundle) {
      const prefix = `assets/${PURCHASES_CHUNK}-`
      if (!Object.keys(bundle).some((file) => file.startsWith(prefix))) {
        this.error(
          `no ${prefix}*.js in the build: expected the purchase library in its own named file`,
        )
      }
    },
  }
}

export const pwaOptions: Partial<VitePWAOptions> = {
  strategies: 'injectManifest',
  srcDir: 'src/sw',
  filename: 'sw.ts',
  registerType: 'autoUpdate',
  manifest: {
    name: 'Crosstune',
    short_name: 'Crosstune',
    description: 'A tune catalog for folk musicians',
    // The page's theme-color tags follow the scheme; the manifest holds the light page color.
    theme_color: '#FFFEFC',
    background_color: '#FFFEFC',
    display: 'standalone',
    start_url: '/',
    scope: '/',
    icons: [
      { src: 'pwa-64x64.png', sizes: '64x64', type: 'image/png' },
      { src: 'pwa-192x192.png', sizes: '192x192', type: 'image/png' },
      { src: 'pwa-512x512.png', sizes: '512x512', type: 'image/png' },
      {
        src: 'maskable-icon-512x512.png',
        sizes: '512x512',
        type: 'image/png',
        purpose: 'maskable',
      },
    ],
  },
  injectManifest: {
    // The worker is built after Sentry uploads and deletes the app's source maps, so a map of
    // it would be served. The worker reports no errors, so it needs none.
    sourcemap: false,
    globPatterns: ['**/*.{js,css,html,ico,png,svg,woff2}'],
    // A purchase needs the network anyway, so caching the purchase library for offline use only
    // adds about 1 MB to every install.
    globIgnores: [`**/${PURCHASES_CHUNK}-*.js`],
  },
}
