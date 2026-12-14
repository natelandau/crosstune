// @vitest-environment node
import { readdirSync, readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { describe, expect, it } from 'vitest'

const webRoot = fileURLToPath(new URL('../..', import.meta.url))
const SHARED_PLAYER_DIRECTORY = 'src/ui/player/'

const BANNED_ICONS = new Set([
  'RotateCcw',
  'RotateCw',
  'SkipBack',
  'SkipForward',
  'Rewind',
  'FastForward',
])
// Kebab-case deep icon paths, such as lucide-react/dist/esm/icons/skip-back.
const BANNED_ICON_PATHS =
  /(?:^|\/)(?:rotate-ccw|rotate-cw|skip-back|skip-forward|rewind|fast-forward)(?:\.[a-z]+)?$/
const LUCIDE_MODULE = /^lucide-react(?:\/.*)?$/
const IMPORT_OR_EXPORT_FROM = /\b(?:import|export)\s+([^;'"]*?)\s*from\s*['"]([^'"]+)['"]/g
const BAR_CANVAS_MODULE = /useBarCanvas$/
const PLAYER_GLYPHS_MODULE = /(?:^|\/)player\/glyphs$/
const ROW_GLYPHS_MODULE = /(?:^|\/)rowGlyphs$/

/** Files outside the shared player that may match a banned pattern, each with its reason. */
const allowances: { file: string; reason: string }[] = [
  {
    file: 'src/features/lists/ListPlayRow.tsx',
    reason: "A list row's play button: a row glyph, not a transport.",
  },
  {
    file: 'src/features/tune/TuneActionButtons.tsx',
    reason: "A tune's Play button, which morphs to Pause or Stop as a list's Play does.",
  },
  {
    file: 'src/features/walkthrough/illustrations/SavedRecording.tsx',
    reason: "The sample recording row's play mark: a row glyph, not a transport.",
  },
  {
    file: 'src/features/walkthrough/illustrations/SampleMediaRow.tsx',
    reason: "The sample media row's play mark: a row glyph, not a transport.",
  },
  {
    file: 'src/features/walkthrough/illustrations/SampleTransportMark.tsx',
    reason: "The sample player row's play or pause mark, the mark a recording row shows.",
  },
]

/** The icon name without the `Lucide` prefix or `Icon` suffix that lucide-react also exports. */
const normalizeIconName = (name: string) =>
  name.replace(/^Lucide(?=[A-Z])/, '').replace(/Icon$/, '')

/** The names an import or export clause takes from its module, before any `as`. */
function importedNames(clause: string): string[] {
  return clause
    .replace(/[{}]/g, ' ')
    .split(',')
    .map(
      (specifier) =>
        specifier
          .trim()
          .replace(/^type\s+/, '')
          .split(/\s+as\s+/)[0] ?? '',
    )
}

/**
 * The banned patterns found in `source`: a canvas, the bar canvas hook, a transport icon, the
 * shared player's glyphs, or the transport's play mark.
 */
function boundaryMatches(source: string) {
  const found: string[] = []
  if (/<canvas[\s/>]/.test(source)) found.push('<canvas')
  for (const [, clause = '', modulePath = ''] of source.matchAll(IMPORT_OR_EXPORT_FROM)) {
    if (BAR_CANVAS_MODULE.test(modulePath)) found.push('useBarCanvas')
    if (PLAYER_GLYPHS_MODULE.test(modulePath)) found.push('ui/player/glyphs')
    if (ROW_GLYPHS_MODULE.test(modulePath)) {
      if (importedNames(clause).includes('TransportMark')) found.push('TransportMark')
      // A namespace import reaches TransportMark as a member, out of a named import's sight.
      const namespace = /\*\s*as\s+(\w+)/.exec(clause)?.[1]
      if (namespace && new RegExp(`\\b${namespace}\\.TransportMark\\b`).test(source))
        found.push('TransportMark')
    }
    if (!LUCIDE_MODULE.test(modulePath)) continue
    if (BANNED_ICON_PATHS.test(modulePath)) found.push(modulePath)
    if (/\*\s*as\s/.test(clause)) found.push('lucide-react namespace import')
    if (clause.trim() === '*') found.push('lucide-react star re-export')
    for (const imported of importedNames(clause)) {
      if (BANNED_ICONS.has(normalizeIconName(imported))) found.push(imported)
    }
  }
  return found
}

let scanned: { file: string; matches: string[] }[] | undefined

/** Every `.tsx` file under src outside the shared player and the tests, with its matches. */
function sourcesOutsideSharedPlayer() {
  if (scanned) return scanned
  const found: { file: string; matches: string[] }[] = []
  for (const entry of readdirSync(`${webRoot}src`, { recursive: true, encoding: 'utf8' })) {
    const file = `src/${entry}`
    if (!file.endsWith('.tsx') || /\.test\.tsx$/.test(file)) continue
    if (file.startsWith(SHARED_PLAYER_DIRECTORY)) continue
    found.push({ file, matches: boundaryMatches(readFileSync(`${webRoot}${file}`, 'utf8')) })
  }
  scanned = found
  return found
}

describe('shared player boundary', () => {
  it.each([
    ['a canvas', 'export const X = () => <canvas />', ['<canvas']],
    ['a canvas with attributes', 'const x = <canvas\n  ref={r} />', ['<canvas']],
    [
      'the bar canvas hook',
      `import { useBarCanvas } from '../../ui/player/useBarCanvas'`,
      ['useBarCanvas'],
    ],
    [
      'a multi-line aliased icon import',
      `import {\n  Play,\n  SkipBack as Back,\n  Rewind,\n} from 'lucide-react'`,
      ['SkipBack', 'Rewind'],
    ],
    [
      'an icon with the Icon suffix',
      `import { RotateCwIcon } from 'lucide-react'`,
      ['RotateCwIcon'],
    ],
    [
      'an icon with the Lucide prefix',
      `import { LucideFastForward } from 'lucide-react'`,
      ['LucideFastForward'],
    ],
    [
      'a namespace import',
      `import * as Icons from 'lucide-react'`,
      ['lucide-react namespace import'],
    ],
    [
      'a kebab-case deep path',
      `import SkipBack from 'lucide-react/dist/esm/icons/skip-back'`,
      ['lucide-react/dist/esm/icons/skip-back', 'SkipBack'],
    ],
    ['a star re-export', `export * from 'lucide-react'`, ['lucide-react star re-export']],
    ['a re-export', `export { SkipForward } from 'lucide-react'`, ['SkipForward']],
    [
      'a shared player glyph',
      `import { NextTuneGlyph } from '../../ui/player/glyphs'`,
      ['ui/player/glyphs'],
    ],
    [
      'the transport mark, aliased',
      `import { Ring, TransportMark as Mark } from '../../ui/rowGlyphs'`,
      ['TransportMark'],
    ],
    [
      'a shared player glyph by a path inside ui',
      `import { SkipBack15Glyph } from './player/glyphs'`,
      ['ui/player/glyphs'],
    ],
    [
      'the transport mark through a namespace import',
      `import * as Row from '../../ui/rowGlyphs'\nconst x = <Row.TransportMark shape="play" />`,
      ['TransportMark'],
    ],
    [
      'a namespace import of the row glyphs for another glyph',
      `import * as Row from '../../ui/rowGlyphs'\nconst x = <Row.Ring />`,
      [],
    ],
    ['another row glyph', `import { Ring, ActionSlot } from '../../ui/rowGlyphs'`, []],
    ['an allowed icon import', `import { Play, Pause } from 'lucide-react'`, []],
    ['a canvas-like tag name', 'const x = <canvasLike />', []],
  ])('finds %s', (_name, source, expected) => {
    expect(boundaryMatches(source)).toEqual(expected)
  })

  it('only the shared player draws waveforms and transport glyphs', () => {
    const allowed = new Set(allowances.map((allowance) => allowance.file))
    const violations = sourcesOutsideSharedPlayer()
      .filter(({ file, matches }) => matches.length > 0 && !allowed.has(file))
      .map(({ file, matches }) => `${file}: ${matches.join(', ')}`)
    expect(violations).toEqual([])
  })

  it('a listed allowance that no longer matches fails', () => {
    const matching = new Set(
      sourcesOutsideSharedPlayer()
        .filter(({ matches }) => matches.length > 0)
        .map(({ file }) => file),
    )
    for (const { file, reason } of allowances) {
      expect(reason, file).not.toBe('')
      expect(matching.has(file), `${file} no longer matches a banned pattern`).toBe(true)
    }
  })
})
