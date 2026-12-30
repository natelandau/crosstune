import { existsSync, readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import { minimatch } from 'minimatch'
import { describe, expect, it } from 'vitest'
import assetsConfig from './pwa-assets.config'
import { pwaOptions, PURCHASES_CHUNK, requirePurchasesChunk } from './pwa.config'
import { APP_SHELL, NAVIGATION_DENYLIST } from './src/sw/navigation'
import { parseBrand, readBrand } from './src/test/brand'

/** Whether the precache config takes a built file: a pattern matches it and no ignore does. */
function precached(file: string): boolean {
  const patterns = pwaOptions.injectManifest?.globPatterns ?? []
  const ignores = pwaOptions.injectManifest?.globIgnores ?? []
  return (
    patterns.some((pattern) => minimatch(file, pattern)) &&
    !ignores.some((pattern) => minimatch(file, pattern))
  )
}

describe('pwaOptions', () => {
  it('never falls back to the shell for the API or the license file', () => {
    expect(NAVIGATION_DENYLIST.some((re) => re.test('/v1/tunes'))).toBe(true)
    expect(NAVIGATION_DENYLIST.some((re) => re.test('/v1/'))).toBe(true)
    expect(NAVIGATION_DENYLIST.some((re) => re.test('/licenses.txt'))).toBe(true)
    expect(NAVIGATION_DENYLIST.some((re) => re.test('/tunes/abc'))).toBe(false)
  })

  // Config only: the built files are checked by a real build.
  it.each([
    'assets/audioStage-abc123.js',
    'assets/SignalsmithStretch-abc123.js',
    'assets/recordingRoutes-abc123.js',
    'assets/module.no-external-abc123.js',
    APP_SHELL,
  ])('precaches %s', (file) => {
    expect(precached(file)).toBe(true)
  })

  it.each([`assets/${PURCHASES_CHUNK}-abc123.js`, 'licenses.txt'])(
    'leaves %s out of the precache',
    (file) => {
      expect(precached(file)).toBe(false)
    },
  )

  it('updates the shell in place and stays enabled', () => {
    expect(pwaOptions.registerType).toBe('autoUpdate')
    expect(pwaOptions.disable).not.toBe(true)
  })

  it('ships every icon the manifest lists', () => {
    const manifest = pwaOptions.manifest
    if (!manifest) throw new Error('manifest is off')
    const icons = manifest.icons ?? []
    expect(icons.length).toBeGreaterThan(0)
    for (const icon of icons) {
      expect(existsSync(resolve(import.meta.dirname, 'public', icon.src)), icon.src).toBe(true)
    }
  })

  it('serves the brand tile as the SVG favicon', () => {
    const served = readFileSync(resolve(import.meta.dirname, 'public/logo.svg'), 'utf8')
    expect(served).toBe(readBrand('icon-dark.svg'))
  })

  it('keeps the whole mark inside the maskable safe zone', () => {
    // A launcher may mask the maskable icon to a circle of 80% of its width. The mark is drawn
    // scaled about the tile's center in the source, then the generator draws the tile at
    // (1 - padding) of the icon, so both factors set how far the mark reaches from the center.
    const preset = assetsConfig.preset
    if (!preset || typeof preset === 'string') throw new Error('preset is not an inline config')
    const padding = preset.maskable.padding ?? 0
    const transform = parseBrand('icon-dark.svg').querySelector('g')?.getAttribute('transform')
    const scale = Number(/scale\(([\d.]+)\)/.exec(transform ?? '')?.[1])
    expect(transform).toContain('translate(256 256)')
    expect(scale).toBeGreaterThan(0)

    const viewBox = parseBrand('mark-dark.svg').documentElement.getAttribute('viewBox') ?? ''
    const [x = NaN, y = NaN, w = NaN, h = NaN] = viewBox.split(' ').map(Number)
    const corners: [number, number][] = [
      [x, y],
      [x + w, y],
      [x, y + h],
      [x + w, y + h],
    ]
    const reach = Math.max(
      ...corners.map(([cx, cy]) => Math.hypot(cx - 256, cy - 256) * scale * (1 - padding)),
    )
    expect(reach).toBeLessThanOrEqual(0.4 * 512)
  })
})

describe('requirePurchasesChunk', () => {
  type GenerateBundle = (this: { error: (message: string) => never }, ...args: unknown[]) => void
  const build = (files: string[]) => {
    const hook = requirePurchasesChunk().generateBundle as GenerateBundle
    const bundle = Object.fromEntries(files.map((file) => [file, {}]))
    hook.call(
      {
        error: (message) => {
          throw new Error(message)
        },
      },
      {},
      bundle,
    )
  }

  it('fails a build that gives the purchase library no file of its own', () => {
    expect(() => build(['assets/index-abc.js', 'assets/Purchases.es-abc.js'])).toThrow(
      PURCHASES_CHUNK,
    )
  })

  it('passes a build with the purchase library in its named file', () => {
    expect(() => build(['assets/index-abc.js', `assets/${PURCHASES_CHUNK}-abc.js`])).not.toThrow()
  })
})
