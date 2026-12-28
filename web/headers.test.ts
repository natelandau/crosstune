import { createHash } from 'node:crypto'
import { readFileSync } from 'node:fs'
import { join } from 'node:path'
import { describe, expect, it } from 'vitest'
import { ANALYTICS_HOST } from './src/usage/config'
import { embedFor } from './src/features/player/embed'
import {
  GOOGLE_PICKER_SCRIPT_URL,
  GOOGLE_SIGN_IN_SCRIPT_URL,
} from './src/features/import/google/googleApis'
import { SHEETS_API_ORIGIN } from './src/config'
import { APPLE_SCRIPT_URL } from './src/features/settings/appleSignIn'
import { MAPKIT_SCRIPT_URL } from './src/platform/mapkit'

/** Parse the Pages `_headers` format: an unindented URL line followed by indented `Name: value` lines. */
function parseHeaders(): Map<string, string[]> {
  const text = readFileSync(join(__dirname, './public/_headers'), 'utf8')
  const rules = new Map<string, string[]>()
  let current: string[] | undefined
  for (const raw of text.split('\n')) {
    const line = raw.trimEnd()
    if (!line || line.startsWith('#')) continue
    if (/^\s/.test(line)) {
      current?.push(line.trim())
    } else {
      current = []
      rules.set(line, current)
    }
  }
  return rules
}

function rulesFor(url: string): string[] {
  return parseHeaders().get(url) ?? []
}

/** Every rule whose pattern matches `path`, as Pages combines them: `*` matches anything and a
 * `:name` placeholder matches one segment. */
function rulesMatching(path: string): string[] {
  return [...parseHeaders()].flatMap(([pattern, rules]) => {
    const source = pattern
      .split(/(\*|:\w+)/)
      .map((part) =>
        part === '*'
          ? '.*'
          : part.startsWith(':')
            ? '[^/]+'
            : part.replace(/[.+?^${}()|[\]\\]/g, '\\$&'),
      )
      .join('')
    return new RegExp(`^${source}$`).test(path) ? rules : []
  })
}

function cspDirective(name: string): string[] {
  const header = rulesFor('/*').find((rule) => rule.startsWith('Content-Security-Policy: '))
  const policy = header?.slice('Content-Security-Policy: '.length) ?? ''
  const directive = policy
    .split(';')
    .map((part) => part.trim().split(/\s+/))
    .find(([directiveName]) => directiveName === name)
  return directive?.slice(1) ?? []
}

describe('_headers', () => {
  it('never lets the service worker or the manifest go stale', () => {
    expect(rulesFor('/sw.js')).toContain('Cache-Control: no-cache')
    expect(rulesFor('/manifest.webmanifest')).toContain('Cache-Control: no-cache')
  })

  it('caches hashed assets for a year', () => {
    expect(rulesFor('/assets/*')).toContain('Cache-Control: public, max-age=31536000, immutable')
  })

  it('hardens every response', () => {
    expect(rulesFor('/*')).toContain('X-Content-Type-Options: nosniff')
    expect(rulesFor('/*')).toContain('X-Frame-Options: DENY')
    expect(rulesFor('/*')).toContain('Referrer-Policy: strict-origin-when-cross-origin')
  })

  it("lets Apple's sign-in script load and answer from its popup", () => {
    expect(cspDirective('script-src')).toContain(new URL(APPLE_SCRIPT_URL).origin)
    // The popup answers the opener by postMessage, which a same-origin opener policy cuts off.
    expect(rulesMatching('/settings/account').join('\n')).not.toMatch(
      /Cross-Origin-Opener-Policy: same-origin(?!-)/,
    )
  })

  it("lets a Google sheet be chosen and read, with no other host of Google's", () => {
    const googleHosts = (name: string) =>
      cspDirective(name).filter((source) => /google|gstatic/.test(source))
    expect(googleHosts('script-src')).toEqual([
      GOOGLE_SIGN_IN_SCRIPT_URL,
      new URL(GOOGLE_PICKER_SCRIPT_URL).origin,
    ])
    expect(googleHosts('frame-src')).toEqual([
      'https://docs.google.com',
      'https://drive.google.com',
    ])
    expect(googleHosts('connect-src')).toEqual([
      'https://accounts.google.com/gsi/',
      SHEETS_API_ORIGIN,
    ])
    // The sign-in window answers its opener, on whichever page the import is open.
    for (const path of ['/catalog', '/settings/import-export']) {
      expect(rulesMatching(path).join('\n'), path).not.toMatch(
        /Cross-Origin-Opener-Policy: same-origin(?!-)/,
      )
    }
  })

  it('keeps every response out of search results', () => {
    expect(rulesFor('/*')).toContain('X-Robots-Tag: noindex')
  })

  it('keeps the app entry and its routes out of search results', () => {
    const html = readFileSync(join(__dirname, './index.html'), 'utf8')
    expect(html).toContain('<script type="module" src="/src/main.tsx"></script>')
    for (const path of ['/', '/index.html', '/catalog', '/settings/stats']) {
      const rules = rulesMatching(path)
      expect(rules, path).toContain('X-Robots-Tag: noindex')
      // A `! Name` line detaches a header an earlier rule set.
      expect(rules, path).not.toContain('! X-Robots-Tag')
      expect(
        rules.filter((rule) => rule.startsWith('X-Robots-Tag:')),
        path,
      ).toEqual(['X-Robots-Tag: noindex'])
    }
  })

  it('allows the inline theme script by its hash and no other inline script', () => {
    const html = readFileSync(join(__dirname, './index.html'), 'utf8')
    const inline = [...html.matchAll(/<script(?![^>]*\bsrc=)[^>]*>([\s\S]*?)<\/script>/g)].map(
      (match) => match[1],
    )
    expect(inline).toHaveLength(1)
    const hash = createHash('sha256')
      .update(inline[0] ?? '')
      .digest('base64')
    expect(cspDirective('script-src')).toContain(`'sha256-${hash}'`)
    expect(cspDirective('script-src')).not.toContain("'unsafe-inline'")
  })

  it('lets every in-app player load', () => {
    const links = [
      { provider: 'youtube', provider_ref: 'dQw4w9WgXcQ', url: '' },
      { provider: 'spotify', provider_ref: 'track:403iATVGis7FqKA0BcTSRt', url: '' },
      { provider: 'apple_music', provider_ref: null, url: 'https://music.apple.com/us/album/x/1' },
      { provider: 'tidal', provider_ref: 'track:1', url: '' },
      { provider: 'soundcloud', provider_ref: null, url: 'https://soundcloud.com/a/b' },
      { provider: 'bandcamp', provider_ref: 'track:1', url: '' },
      { provider: 'internet_archive', provider_ref: 'item', url: '' },
    ]
    for (const link of links) {
      const embed = embedFor(link)
      expect(embed, link.provider).not.toBeNull()
      expect(cspDirective('frame-src')).toContain(new URL(embed!.src).origin)
    }
  })

  it('lets the in-dock audio player load Slippery-Hill files', () => {
    expect(cspDirective('media-src')).toContain('https://www.slippery-hill.com')
  })

  it('lets the pitch stage load its AudioWorklet and WebAssembly', () => {
    expect(cspDirective('script-src')).toContain('blob:')
    expect(cspDirective('script-src')).toContain("'wasm-unsafe-eval'")
    expect(cspDirective('script-src')).not.toContain("'unsafe-eval'")
  })

  it('connect-src allows the analytics relay', () => {
    expect(cspDirective('connect-src')).toContain(ANALYTICS_HOST)
    expect(cspDirective('script-src')).not.toContain(ANALYTICS_HOST)
  })

  it('lets RevenueCat checkout load Stripe and reach both providers', () => {
    expect(cspDirective('script-src')).toEqual(
      expect.arrayContaining(['https://js.stripe.com', 'https://*.js.stripe.com']),
    )
    expect(cspDirective('frame-src')).toEqual(
      expect.arrayContaining([
        'https://js.stripe.com',
        'https://*.js.stripe.com',
        'https://hooks.stripe.com',
        'https://checkout.stripe.com',
      ]),
    )
    expect(cspDirective('connect-src')).toEqual(
      expect.arrayContaining([
        'https://api.revenuecat.com',
        'https://e.revenue.cat',
        'https://api.stripe.com',
        'https://checkout.stripe.com',
      ]),
    )
  })

  it("lets RevenueCat checkout show the app's branding images and font", () => {
    expect(cspDirective('img-src')).toEqual(
      expect.arrayContaining(['https://*.stripe.com', 'https://da08ctfrofx1b.cloudfront.net']),
    )
    expect(cspDirective('font-src')).toEqual(["'self'", 'https://da08ctfrofx1b.cloudfront.net'])
  })

  it("allows payment only in Stripe's frames", () => {
    const policy = rulesFor('/*').find((rule) => rule.startsWith('Permissions-Policy: '))
    const payment = policy?.match(/(?:^Permissions-Policy: |, )payment=\(([^)]*)\)/)?.[1]
    expect(payment?.split(' ')).toEqual([
      '"https://js.stripe.com"',
      '"https://*.js.stripe.com"',
      '"https://checkout.stripe.com"',
    ])
  })

  it('lets MapKit JS load, draw tiles and snapshots, and run its worker', () => {
    expect(cspDirective('script-src')).toContain(new URL(MAPKIT_SCRIPT_URL).origin)
    expect(cspDirective('connect-src')).toEqual(
      expect.arrayContaining(['https://*.apple-mapkit.com', 'blob:']),
    )
    expect(cspDirective('img-src')).toContain('https://*.apple-mapkit.com')
    expect(cspDirective('worker-src')).toContain('https://*.apple-mapkit.com')
    // Only the script host runs code; tiles and services do not.
    expect(cspDirective('script-src')).not.toContain('https://*.apple-mapkit.com')
  })

  it('lets the session recorder start its worker from a blob URL', () => {
    expect(cspDirective('worker-src')).toContain('blob:')
  })

  it.each(['geolocation', 'microphone'])('allows the %s for the app itself', (feature) => {
    expect(rulesFor('/*')).toContainEqual(
      expect.stringMatching(new RegExp(`^Permissions-Policy: .*${feature}=\\(self\\)`)),
    )
  })

  it('refuses framing', () => {
    expect(cspDirective('frame-ancestors')).toEqual(["'none'"])
    expect(cspDirective('object-src')).toEqual(["'none'"])
  })
})
