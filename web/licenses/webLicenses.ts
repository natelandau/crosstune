// The hand-kept part of the web app's license file, and the plugin that writes the file. Every
// other package in the file comes from the build's own list of modules.
import { writeFileSync } from 'node:fs'
import { join, resolve } from 'node:path'
import type { Plugin, ResolvedConfig } from 'vite'
import { LICENSE_FILE, licenseText, type CommittedText, type HandKeptLicense } from './licenseFile'

const committed = (
  file: string,
  license: string,
  source: string,
  version?: string,
): CommittedText => ({
  file: join(import.meta.dirname, 'texts', file),
  license,
  source,
  version,
})

const IN_CSS = 'Its code reaches the build through CSS, which lists no modules.'
const HELPER_CODE = 'It adds helper code to the build that belongs to no file.'
const IN_PURCHASES =
  'RevenueCat ships it inside its own file. After an update of @revenuecat/purchases-js, compare ' +
  'this list with the packages that its source imports.'
const IN_DEXIE = "Dexie ships it inside its own file, as that file's source map shows."
const IN_STRETCH = 'It is compiled into the WebAssembly file, and the package does not name it.'

const PURCHASES = '@revenuecat/purchases-js'

const WEB_LICENSES: readonly HandKeptLicense[] = [
  { name: 'tailwindcss', reason: IN_CSS },
  { name: '@fontsource-variable/geist', reason: IN_CSS },

  {
    name: 'vite',
    reason: HELPER_CODE,
    modulePrefix: '\0vite/',
    // The rest of the text covers the packages inside Vite itself, which the build does not hold.
    endsBefore: '# Licenses of bundled dependencies',
  },
  { name: 'rolldown', partOf: 'vite', reason: HELPER_CODE, modulePrefix: '\0rolldown/' },
  { name: 'vite-plugin-pwa', reason: HELPER_CODE, modulePrefix: '/@vite-plugin-pwa/' },
  {
    name: '@sentry/bundler-plugins',
    reason: 'It adds a line to every file of a production build, after the modules are listed.',
  },

  {
    name: 'fflate',
    partOf: 'posthog-js',
    reason: "PostHog ships it inside its own file, as that file's source map shows.",
  },
  {
    name: 'safari-14-idb-fix',
    partOf: 'dexie',
    reason: IN_DEXIE,
    committed: committed(
      'apache-2.0.txt',
      'Apache-2.0',
      'https://github.com/jakearchibald/safari-14-idb-fix/blob/v3.0.0/LICENSE',
    ),
  },
  {
    name: 'tslib',
    partOf: 'dexie',
    reason: IN_DEXIE,
    committed: committed(
      'tslib.txt',
      '0BSD',
      'https://github.com/microsoft/tslib/blob/v2.8.1/LICENSE.txt',
    ),
  },
  {
    name: 'React Spectrum notices',
    partOf: 'react-aria',
    reason:
      'Files of react-aria and @internationalized/date name this NOTICE file for the code they ' +
      'copy, and no package holds it.',
    committed: committed(
      'react-spectrum-notice.txt',
      'see the text',
      'https://github.com/adobe/react-spectrum/blob/react-aria@3.54.0/NOTICE.txt',
    ),
  },

  {
    name: 'signalsmith-stretch',
    reason: 'The package holds no license file.',
    committed: committed(
      'signalsmith-stretch.txt',
      'MIT',
      // The repository has no tag for 1.3.2. This one is the latest before it.
      'https://signalsmith-audio.co.uk/code/stretch.git, LICENSE.txt at the tag 1.3.1',
      '1.3.2',
    ),
  },
  {
    name: 'signalsmith-linear',
    partOf: 'signalsmith-stretch',
    reason: IN_STRETCH,
    committed: committed(
      'signalsmith-linear.txt',
      'MIT',
      'https://github.com/Signalsmith-Audio/linear/blob/0.1.2/LICENSE.txt',
    ),
  },
  {
    name: 'emscripten',
    partOf: 'signalsmith-stretch',
    reason: IN_STRETCH,
    committed: committed(
      'emscripten.txt',
      'MIT OR NCSA',
      // The package does not say which version built it. This one was the latest at its release.
      'https://github.com/emscripten-core/emscripten/blob/4.0.10/LICENSE',
    ),
  },

  {
    name: '@paddle/paddle-js',
    partOf: PURCHASES,
    reason: IN_PURCHASES,
    committed: committed(
      'apache-2.0.txt',
      'Apache-2.0',
      'https://github.com/PaddleHQ/paddle-js-wrapper/blob/v1.6.4/LICENSE',
    ),
  },
  {
    name: '@payrails/web-sdk',
    partOf: PURCHASES,
    reason: IN_PURCHASES,
    committed: committed(
      'payrails-web-sdk.txt',
      'MIT',
      'https://unpkg.com/@payrails/web-sdk@6.11.0/LICENSE',
    ),
  },
  {
    name: '@revenuecat/purchases-ui-js',
    partOf: PURCHASES,
    reason: IN_PURCHASES,
    committed: committed(
      'purchases-ui-js.txt',
      'MIT',
      'https://unpkg.com/@revenuecat/purchases-ui-js@4.22.0/LICENSE',
    ),
  },
  {
    name: '@stripe/stripe-js',
    partOf: PURCHASES,
    reason: IN_PURCHASES,
    committed: committed(
      'stripe-js.txt',
      'MIT',
      'https://github.com/stripe/stripe-js/blob/v9.7.0/LICENSE',
    ),
  },
  {
    name: 'dijkstrajs',
    partOf: PURCHASES,
    reason: IN_PURCHASES,
    committed: committed(
      'dijkstrajs.txt',
      'MIT',
      'https://github.com/tcort/dijkstrajs/blob/v1.0.3/LICENSE.md',
    ),
  },
  {
    name: 'http-status-codes',
    partOf: PURCHASES,
    reason: IN_PURCHASES,
    committed: committed(
      'http-status-codes.txt',
      'MIT',
      'https://github.com/prettymuchbryce/http-status-codes/blob/v2.3.0/LICENSE',
    ),
  },
  {
    name: 'qrcode',
    partOf: PURCHASES,
    reason: IN_PURCHASES,
    committed: committed(
      'qrcode.txt',
      'MIT',
      'https://github.com/soldair/node-qrcode/blob/v1.5.4/license',
    ),
  },
  {
    name: 'svelte',
    partOf: PURCHASES,
    reason: IN_PURCHASES,
    committed: committed(
      'svelte.txt',
      'MIT',
      'https://github.com/sveltejs/svelte/blob/svelte@5.46.4/LICENSE.md',
    ),
  },
]

/** Write the license file beside the built app, or fail the build when a text is missing. */
export function writeLicenseFile(moduleIds: ReadonlySet<string>): Plugin {
  let config: ResolvedConfig
  return {
    name: 'write-license-file',
    apply: 'build',
    enforce: 'post',
    configResolved(resolved) {
      config = resolved
    },
    closeBundle: {
      // After vite-plugin-pwa, which builds the service worker in this same hook.
      order: 'post',
      sequential: true,
      handler(error) {
        if (error) return
        const text = licenseText({
          title: 'Open source licenses for the Crosstune web app',
          root: config.root,
          moduleIds,
          handKept: WEB_LICENSES,
        })
        writeFileSync(join(resolve(config.root, config.build.outDir), LICENSE_FILE), text)
      },
    },
  }
}
