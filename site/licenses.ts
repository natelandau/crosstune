// Writes /licenses.txt, with the license of every open source package whose code, icons, or fonts
// the built site holds. The packages in its scripts come from the build's own list of modules.
import { writeFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import type { AstroIntegration } from 'astro'
import {
  LICENSE_FILE,
  licenseText,
  recordModules,
  type HandKeptLicense,
} from '../web/licenses/licenseFile.ts'

const COMMITTED_FONT = 'src/assets/fonts holds a part of this font, which `just fonts` writes.'
const IN_POSTHOG = "PostHog ships it inside its own file, as that file's source map shows."

const SITE_LICENSES: readonly HandKeptLicense[] = [
  { name: '@fontsource-variable/geist', reason: COMMITTED_FONT },
  { name: '@fontsource-variable/schibsted-grotesk', reason: COMMITTED_FONT },
  { name: '@fontsource/caveat', reason: COMMITTED_FONT },
  { name: 'lucide', reason: 'The build draws its icons into the pages, not into a script.' },
  { name: 'dompurify', partOf: 'posthog-js', reason: IN_POSTHOG },
  { name: 'fflate', partOf: 'posthog-js', reason: IN_POSTHOG },
  {
    name: 'vite',
    partOf: 'astro',
    reason: 'It adds helper code to the build that belongs to no file.',
    modulePrefix: '\0vite/',
    // The rest of the text covers the packages inside Vite itself, which the build does not hold.
    endsBefore: '# Licenses of bundled dependencies',
  },
]

export function licenseFile(): AstroIntegration {
  const moduleIds = new Set<string>()
  return {
    name: 'license-file',
    hooks: {
      'astro:config:setup': ({ updateConfig }) => {
        const plugin = {
          ...recordModules(moduleIds),
          // The other environments build the code that draws the pages, which no browser gets.
          applyToEnvironment: ({ name }: { name: string }) => name === 'client',
        }
        updateConfig({ vite: { plugins: [plugin] } })
      },
      'astro:build:done': ({ dir }) => {
        const text = licenseText({
          title: 'Open source licenses for crosstune.app',
          root: fileURLToPath(new URL('.', import.meta.url)),
          moduleIds,
          handKept: SITE_LICENSES,
        })
        writeFileSync(new URL(LICENSE_FILE, dir), text)
      },
    },
  }
}
