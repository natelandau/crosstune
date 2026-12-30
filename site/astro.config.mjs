import sitemap from '@astrojs/sitemap'
import { defineConfig } from 'astro/config'
import { licenseFile } from './licenses.ts'

export default defineConfig({
  site: 'https://crosstune.app',
  output: 'static',
  trailingSlash: 'never',
  integrations: [sitemap(), licenseFile()],
})
