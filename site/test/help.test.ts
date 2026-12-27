import { describe, expect, it } from 'vitest'
import { readPage } from './dist'

const importPages = [
  '/help/import/photos',
  '/help/import/google-sheets',
  '/help/import/paste',
  '/help/import/playlists',
  '/help/import/files',
]

describe('/help/import', () => {
  const doc = readPage('/help/import')

  it('has one h1', () => {
    expect(doc.querySelectorAll('h1')).toHaveLength(1)
  })

  it.each(importPages)('links to %s', (path) => {
    expect(doc.querySelector(`main a[href="${path}"]`)).not.toBeNull()
  })
})

describe.each(importPages)('%s', (path) => {
  const doc = readPage(path)

  it('has one h1', () => {
    expect(doc.querySelectorAll('h1')).toHaveLength(1)
  })

  it('links back to the import page', () => {
    const hrefs = [...doc.querySelectorAll('main a')].map((a) => a.getAttribute('href') ?? '')
    expect(hrefs.some((href) => href.split('#')[0] === '/help/import')).toBe(true)
  })
})

// The apps link to these sections, and an installed app keeps its links after the site changes.
describe('help sections that the apps open', () => {
  it.each([
    ['/help/import/files', 'check-the-columns'],
    ['/help/import', 'tunes-with-the-same-name'],
  ])('%s has the section #%s', (path, id) => {
    expect(readPage(path).getElementById(id)).not.toBeNull()
  })
})

describe('/help/tuner', () => {
  const doc = readPage('/help/tuner')
  const text = (doc.body.textContent ?? '').replace(/\s+/g, ' ')

  it('has one h1', () => {
    expect(doc.querySelectorAll('h1')).toHaveLength(1)
  })

  it.each([/open/i, /read/i, /reference pitch/i, /upright bass/i])(
    'has a heading matching %s',
    (pattern) => {
      const headings = [...doc.querySelectorAll('h2')].map((h) => h.textContent ?? '')
      expect(headings.some((h) => pattern.test(h))).toBe(true)
    },
  )

  it('tells a bass player to hold the phone near the bridge', () => {
    expect(text).toContain('near the bridge')
  })
})

describe('/support', () => {
  it('links the import help page', () => {
    expect(readPage('/support').querySelector('a[href="/help/import"]')).not.toBeNull()
  })

  it('links the tuner help page from support', () => {
    expect(readPage('/support').querySelector('a[href="/help/tuner"]')).not.toBeNull()
  })
})
