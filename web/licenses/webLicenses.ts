// The hand-kept part of the web app's license file, and the plugin that writes the file. Every
// other package in the file comes from the build's own list of modules.
import { writeFileSync } from 'node:fs'
import { join, resolve } from 'node:path'
import type { Plugin, ResolvedConfig } from 'vite'
import {
  LICENSE_FILE,
  licenseText,
  type CheckedVersion,
  type CommittedText,
  type HandKeptLicense,
} from './licenseFile'

const committed = (file: string, license: string, source: string): CommittedText => ({
  file: join(import.meta.dirname, 'texts', file),
  license,
  source,
})

const IN_CSS = 'Its code reaches the build through CSS, which lists no modules.'
const HELPER_CODE = 'It adds helper code to the build that belongs to no file.'
const IN_PURCHASES = 'RevenueCat ships it inside its own file, which has no source map.'
const IN_PAYRAILS = 'Payrails ships it inside its own file, which RevenueCat ships inside its own.'
const IN_DEXIE = "Dexie ships it inside its own file, as that file's source map shows."
const IN_STRETCH = 'It is compiled into the WebAssembly file, and the package does not name it.'

const PURCHASES_CHECKED: CheckedVersion = {
  version: '1.84.1',
  compare:
    "compare the entries that are part of it in webLicenses.ts, and their versions, with the packages that RevenueCat's source imports at the tag of the installed version, and with the packages inside the file of @payrails/web-sdk",
}

/** An entry for a package inside RevenueCat's file. */
const inPurchases = (
  name: string,
  version: string | undefined,
  text: CommittedText,
  reason = IN_PURCHASES,
): HandKeptLicense => ({
  name,
  partOf: '@revenuecat/purchases-js',
  version,
  checked: PURCHASES_CHECKED,
  reason,
  committed: text,
})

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
    name: '@stripe/react-stripe-js',
    partOf: '@clerk/shared',
    reason: 'A source file of @clerk/shared is a changed copy of it, as the file itself says.',
    committed: committed(
      'react-stripe-js.txt',
      'MIT',
      // The text ends in the middle of its last sentence there too.
      'https://github.com/stripe/react-stripe-js/blob/v3.1.1/LICENSE',
    ),
  },
  {
    name: 'React Spectrum notices',
    partOf: 'react-aria',
    checked: {
      version: '3.54.0',
      compare:
        'compare texts/react-spectrum-notice.txt with NOTICE.txt in github.com/adobe/react-spectrum at the tag of the installed version',
    },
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
    checked: {
      version: '1.3.2',
      compare:
        "compare texts/signalsmith-stretch.txt with the project's LICENSE.txt, and the entries that are part of it with the code its WebAssembly file is built from",
    },
    reason: 'The package holds no license file.',
    committed: committed(
      'signalsmith-stretch.txt',
      'MIT',
      // The repository has no tag for 1.3.2. This one is the latest before it.
      'https://signalsmith-audio.co.uk/code/stretch.git, LICENSE.txt at the tag 1.3.1',
    ),
  },
  {
    name: 'signalsmith-linear',
    partOf: 'signalsmith-stretch',
    version: '0.1.2',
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

  inPurchases(
    '@paddle/paddle-js',
    '1.6.4',
    committed(
      'apache-2.0.txt',
      'Apache-2.0',
      'https://github.com/PaddleHQ/paddle-js-wrapper/blob/v1.6.4/LICENSE',
    ),
  ),
  inPurchases(
    '@payrails/web-sdk',
    '6.11.0',
    committed('payrails-web-sdk.txt', 'MIT', 'https://unpkg.com/@payrails/web-sdk@6.11.0/LICENSE'),
  ),
  inPurchases(
    '@revenuecat/purchases-ui-js',
    '4.22.0',
    committed(
      'purchases-ui-js.txt',
      'MIT',
      'https://unpkg.com/@revenuecat/purchases-ui-js@4.22.0/LICENSE',
    ),
  ),
  inPurchases(
    '@stripe/stripe-js',
    '9.7.0',
    committed('stripe-js.txt', 'MIT', 'https://github.com/stripe/stripe-js/blob/v9.7.0/LICENSE'),
  ),
  inPurchases(
    'dijkstrajs',
    '1.0.3',
    committed(
      'dijkstrajs.txt',
      'MIT',
      'https://github.com/tcort/dijkstrajs/blob/v1.0.3/LICENSE.md',
    ),
  ),
  inPurchases(
    'http-status-codes',
    '2.3.0',
    committed(
      'http-status-codes.txt',
      'MIT',
      'https://github.com/prettymuchbryce/http-status-codes/blob/v2.3.0/LICENSE',
    ),
  ),
  inPurchases(
    'qrcode',
    '1.5.4',
    committed('qrcode.txt', 'MIT', 'https://github.com/soldair/node-qrcode/blob/v1.5.4/license'),
  ),
  inPurchases(
    'svelte',
    '5.46.4',
    committed(
      'svelte.txt',
      'MIT',
      'https://github.com/sveltejs/svelte/blob/svelte@5.46.4/LICENSE.md',
    ),
  ),
  inPurchases(
    'regenerator-runtime',
    undefined,
    committed(
      'regenerator-runtime.txt',
      'MIT',
      'https://github.com/facebook/regenerator/blob/regenerator-runtime@0.14.1/LICENSE',
    ),
    "Babel copied it into the file of @paddle/paddle-js, which is inside RevenueCat's own.",
  ),
  inPurchases(
    'framebus',
    '6.2.0',
    committed('framebus.txt', 'MIT', 'https://github.com/braintree/framebus/blob/6.2.0/LICENSE'),
    IN_PAYRAILS,
  ),
  inPurchases(
    '@braintree/uuid',
    '2.0.0',
    committed('braintree-uuid.txt', 'MIT', 'https://github.com/braintree/uuid/blob/v2.0.0/LICENSE'),
    IN_PAYRAILS,
  ),
  inPurchases(
    'deepmerge',
    // The code is the same in 4.3.0 and 4.3.1, and so is the license text.
    undefined,
    committed(
      'deepmerge.txt',
      'MIT',
      'https://github.com/TehShrike/deepmerge/blob/v4.3.1/license.txt',
    ),
    IN_PAYRAILS,
  ),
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
