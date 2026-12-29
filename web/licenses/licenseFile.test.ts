// @vitest-environment node
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { dirname, join } from 'node:path'
import { beforeEach, describe, expect, it, onTestFinished } from 'vitest'
import { licenseText, type HandKeptLicense } from './licenseFile'

let root: string

beforeEach(() => {
  root = mkdtempSync(join(tmpdir(), 'licenses-'))
  onTestFinished(() => rmSync(root, { recursive: true }))
})

function write(path: string, text: string): string {
  const file = join(root, path)
  mkdirSync(dirname(file), { recursive: true })
  writeFileSync(file, text)
  return file
}

/** Install a package with the given files, and return the ID of the module it puts in a build. */
function install(name: string, files: Record<string, string>, version = '1.0.0'): string {
  const folder = `node_modules/${name}`
  write(`${folder}/package.json`, JSON.stringify({ name, version, license: 'MIT' }))
  for (const [file, text] of Object.entries(files)) write(`${folder}/${file}`, text)
  return write(`${folder}/dist/index.js`, '')
}

const build = (moduleIds: string[], handKept: HandKeptLicense[] = []) =>
  licenseText({ title: 'Licenses', root, moduleIds, handKept })

const occurrences = (text: string, part: string) => text.split(part).length - 1

describe('licenseText', () => {
  it('lists each bundled package once, sorted by name, with its version and license', () => {
    const zebra = install('zebra', { LICENSE: 'Copyright Zebra' }, '2.1.0')
    const ant = install('@scope/ant', { 'license.md': 'Copyright Ant' })
    const own = write('src/main.ts', '')

    const text = build([zebra, `${zebra}?used`, own, ant])

    expect(text).toMatch(/@scope\/ant 1\.0\.0\nLicense: MIT\n\nCopyright Ant[^]*zebra 2\.1\.0\n/)
    expect(occurrences(text, 'zebra 2.1.0')).toBe(1)
  })

  it('adds the NOTICE file of a package', () => {
    const text = build([install('ant', { LICENSE: 'Copyright Ant', NOTICE: 'Ant notice' })])
    expect(text).toContain('Copyright Ant')
    expect(text).toContain('Ant notice')
  })

  it('writes a text that several packages share once, and names where it is', () => {
    const text = build([
      install('ant', { LICENSE: 'Shared terms\nof use' }),
      install('bee', { LICENSE: 'Shared terms of use\n' }),
      install('cat', { LICENSE: 'Copyright Cat. Shared terms of use' }),
    ])
    expect(text.match(/^Shared terms/gm)).toHaveLength(1)
    expect(text).toMatch(/bee 1\.0\.0\nLicense: MIT\n\n.*\bant 1\.0\.0\b/)
    expect(text).toContain('Copyright Cat. Shared terms of use')
  })

  it('takes a hand-kept text from the package, or from a dependency of the package', () => {
    install('styles', { LICENSE: 'Copyright Styles' })
    install('host', { LICENSE: 'Copyright Host' }, '3.0.0')
    install('host/node_modules/inner', { LICENSE: 'Copyright Inner' })
    write(
      'node_modules/host/node_modules/inner/package.json',
      JSON.stringify({ name: 'inner', version: '1.0.0', license: 'ISC' }),
    )

    const text = build(
      [],
      [
        { name: 'styles', reason: 'CSS' },
        { name: 'inner', partOf: 'host', reason: 'Bundled' },
      ],
    )

    expect(text).toContain('styles 1.0.0\nLicense: MIT\n\nCopyright Styles')
    expect(text).toContain('inner (part of host 3.0.0)\nLicense: ISC\n\nCopyright Inner')
  })

  it('takes a committed text for a bundled package that has none', () => {
    const committed: HandKeptLicense = {
      name: 'ant',
      reason: 'No license file',
      committed: {
        file: write('texts/ant.txt', 'Copyright Ant'),
        license: 'MIT',
        source: 'https://example.com/ant',
        version: '1.0.0',
      },
    }
    const ant = install('ant', {})

    expect(occurrences(build([ant], [committed]), 'Copyright Ant')).toBe(1)

    install('ant', {}, '1.1.0')
    expect(() => build([ant], [committed])).toThrow(/ant.*1\.1\.0.*1\.0\.0/)
  })

  it('leaves out the part of a text that covers code the build does not hold', () => {
    install('tool', { LICENSE: 'Copyright Tool\n# Other code\nCopyright Other' })
    const entry = { name: 'tool', reason: 'Helper code' }

    const text = build([], [{ ...entry, endsBefore: '# Other code' }])

    expect(text).toContain('Copyright Tool')
    expect(text).not.toContain('Copyright Other')
    expect(() => build([], [{ ...entry, endsBefore: '# Missing' }])).toThrow(/tool.*# Missing/)
  })

  it('fails for a bundled package with no license text', () => {
    const ant = install('ant', { NOTICE: 'Ant notice' })
    expect(() => build([ant])).toThrow(/ant 1\.0\.0.*LICENSE/)
  })

  it('fails for a hand-kept package that is not installed', () => {
    expect(() => build([], [{ name: 'gone', reason: 'CSS' }])).toThrow(/gone.*not installed/)
    const inner = { name: 'inner', partOf: 'gone', reason: 'Bundled' }
    expect(() => build([], [inner])).toThrow(/gone.*not installed/)
  })

  it('fails for a committed text that is missing', () => {
    install('host', { LICENSE: 'Copyright Host' })
    const file = join(root, 'texts/none.txt')
    const committed = { file, license: 'MIT', source: 'https://example.com' }
    expect(() =>
      build([], [{ name: 'inner', partOf: 'host', reason: 'Bundled', committed }]),
    ).toThrow(/inner.*none\.txt/)
  })

  it('fails for code a build tool adds, unless an entry covers it', () => {
    install('tool', { LICENSE: 'Copyright Tool' })
    const helper = '\0tool/helper.js'
    expect(() => build([helper])).toThrow(/tool\/helper\.js/)
    expect(
      build([helper], [{ name: 'tool', reason: 'Helper code', modulePrefix: '\0tool/' }]),
    ).toContain('Copyright Tool')
  })
})
