// @vitest-environment node
import { spawnSync } from 'node:child_process'
import { mkdtempSync, readFileSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { describe, expect, it } from 'vitest'

const SCRIPT = fileURLToPath(new URL('./vocabulary.ts', import.meta.url))

function generate(schemas: Record<string, unknown>) {
  const dir = mkdtempSync(join(tmpdir(), 'vocabulary-'))
  const input = join(dir, 'openapi.json')
  const output = join(dir, 'vocabulary.ts')
  writeFileSync(input, JSON.stringify({ components: { schemas } }))
  const result = spawnSync(process.execPath, [SCRIPT, input, output], { encoding: 'utf8' })
  return {
    status: result.status,
    stderr: result.stderr,
    text: result.status === 0 ? readFileSync(output, 'utf8') : '',
  }
}

const ROWS = {
  TuneRow: {
    properties: {
      title: { type: 'string', maxLength: 200 },
      alternate_titles: { type: 'array', items: { type: 'string', maxLength: 200 } },
      genre: { anyOf: [{ type: 'string', maxLength: 100 }, { type: 'null' }] },
      is_crooked: { type: 'boolean' },
      mode: { anyOf: [{ $ref: '#/components/schemas/Mode' }, { type: 'null' }] },
    },
  },
  UserTuneRow: {
    properties: { learned_from: { anyOf: [{ type: 'string', maxLength: 200 }, { type: 'null' }] } },
  },
  InstrumentTuning: {
    properties: { tuning: { anyOf: [{ type: 'string', maxLength: 100 }, { type: 'null' }] } },
  },
  ListRow: {
    properties: {
      id: { type: 'string', format: 'uuid' },
      name: { type: 'string', maxLength: 200 },
      updated_at: { type: 'string', format: 'date-time' },
    },
  },
  RecordingLinkRow: { properties: { url: { type: 'string', maxLength: 2048 } } },
  RecordingRow: {
    properties: { label: { anyOf: [{ type: 'string', maxLength: 200 }, { type: 'null' }] } },
  },
  RecordingLoopRow: {
    properties: {
      label: { anyOf: [{ type: 'string', maxLength: 100 }, { type: 'null' }] },
      start_ms: { type: 'integer', minimum: 0 },
      color: { type: 'integer', minimum: 0, maximum: 5 },
    },
  },
  UserSettingsRow: {
    properties: { tuner_a4_hz: { type: 'integer', minimum: 430, maximum: 450 } },
  },
  TombstoneUrl: { type: 'string', const: 'https://example.test/deleted' },
  MaxCascadedRows: { type: 'integer', const: 7 },
  CascadingTables: { type: 'array', items: { type: 'string' }, const: ['tunes', 'lists'] },
  ViolinTunings: { type: 'array', items: { type: 'string' }, const: ['Standard (GDAE)'] },
  CascadeEdge: {
    type: 'object',
    properties: {
      parent: { type: 'string' },
      child: { type: 'string' },
      column: { type: 'string' },
      action: { type: 'string', enum: ['delete', 'unfile'] },
    },
    required: ['parent', 'child', 'column', 'action'],
  },
  CascadeEdges: {
    type: 'array',
    items: { $ref: '#/components/schemas/CascadeEdge' },
    const: [
      { action: 'unfile', child: 'recordings', column: 'tune_id', parent: 'tunes' },
      { action: 'delete', child: 'list_items', column: 'list_id', parent: 'lists' },
    ],
  },
  PlaceRow: {
    properties: { name: { type: 'string', maxLength: 200 } },
  },
  RecordingData: {
    properties: {
      speed_percent: { type: 'integer', minimum: 50, maximum: 150 },
      pitch_cents: { type: 'integer', minimum: -1200, maximum: 1200 },
      trim_start_ms: { type: 'integer', minimum: 0 },
      place_accuracy_m: {
        anyOf: [{ type: 'integer', minimum: 0, maximum: 1000000 }, { type: 'null' }],
      },
      isolate_pan_start: {
        anyOf: [{ type: 'integer', minimum: -100, maximum: 100 }, { type: 'null' }],
      },
      isolate_pan_end: {
        anyOf: [{ type: 'integer', minimum: -100, maximum: 100 }, { type: 'null' }],
      },
      isolate_low_hz: {
        anyOf: [{ type: 'integer', minimum: 40, maximum: 16000 }, { type: 'null' }],
      },
      isolate_high_hz: {
        anyOf: [{ type: 'integer', minimum: 40, maximum: 16000 }, { type: 'null' }],
      },
    },
  },
}

describe('vocabulary generator', () => {
  it('emits an as-const array and a union type for each known enum, in declaration order', () => {
    const { status, text } = generate({
      ...ROWS,
      Mode: { type: 'string', enum: ['major', 'minor', 'other'] },
    })
    expect(status).toBe(0)
    expect(text).toContain("export const MODES = ['major', 'minor', 'other'] as const")
    expect(text).toContain('export type Mode = (typeof MODES)[number]')
  })

  it('emits one limits object per row, merging tune and user tune, from direct, nullable, and array item limits', () => {
    const { text } = generate({ ...ROWS, Mode: { type: 'string', enum: ['major'] } })
    expect(text).toContain(
      [
        'export const TUNE_LIMITS = {',
        '  title: 200,',
        '  alternate_titles: 200,',
        '  genre: 100,',
        '  learned_from: 200,',
        '  tuning: 100,',
        '} as const',
      ].join('\n'),
    )
    expect(text).toContain('export const LIST_LIMITS = {\n  name: 200,\n} as const')
    expect(text).toContain('export const LINK_LIMITS = {\n  url: 2048,\n} as const')
    expect(text).toContain('export const RECORDING_LIMITS = {\n  label: 200,\n} as const')
    expect(text).toContain('export const PLACE_LIMITS = {\n  name: 200,\n} as const')
    expect(text).toContain('export const LOOP_LIMITS = {\n  label: 100,\n} as const')
    expect(text).not.toContain('is_crooked')
    expect(text).not.toContain('mode:')
  })

  it('emits an array of limited strings with a count cap as its item length and a count', () => {
    const tune = {
      properties: {
        ...ROWS.TuneRow.properties,
        alternate_titles: {
          type: 'array',
          maxItems: 50,
          items: { type: 'string', maxLength: 200 },
        },
      },
    }
    const { text } = generate({ ...ROWS, TuneRow: tune, Mode: { type: 'string', enum: ['major'] } })
    expect(text).toContain('  alternate_titles: 200,\n  alternate_titles_count: 50,\n')
  })

  it('names the isolate effect list', () => {
    const { text } = generate({
      ...ROWS,
      Mode: { type: 'string', enum: ['major'] },
      IsolateEffect: { type: 'string', enum: ['solo', 'mute'] },
    })
    expect(text).toContain("export const ISOLATE_EFFECTS = ['solo', 'mute'] as const")
  })

  it('emits each constant schema as a named value', () => {
    const { text } = generate({ ...ROWS, Mode: { type: 'string', enum: ['major'] } })
    expect(text).toContain("export const TOMBSTONE_URL = 'https://example.test/deleted'")
    expect(text).toContain('export const MAX_CASCADED_ROWS = 7')
    expect(text).toContain("export const CASCADING_TABLES = ['tunes', 'lists'] as const")
  })

  it('emits a constant list of objects as an as-const array, keys in schema order, with its item type', () => {
    const { status, text } = generate({ ...ROWS, Mode: { type: 'string', enum: ['major'] } })
    expect(status).toBe(0)
    expect(text).toContain(
      [
        'export const CASCADE_EDGES = [',
        "  { parent: 'tunes', child: 'recordings', column: 'tune_id', action: 'unfile' },",
        "  { parent: 'lists', child: 'list_items', column: 'list_id', action: 'delete' },",
        '] as const',
        'export type CascadeEdge = (typeof CASCADE_EDGES)[number]',
      ].join('\n'),
    )
  })

  it('fails on a constant list of objects whose item schema the document lacks', () => {
    const rows = Object.fromEntries(Object.entries(ROWS).filter(([name]) => name !== 'CascadeEdge'))
    const { status, stderr } = generate({ ...rows, Mode: { type: 'string', enum: ['major'] } })
    expect(status).toBe(1)
    expect(stderr).toContain('CascadeEdge')
  })

  it('fails on a constant schema the document lacks', () => {
    const rows = Object.fromEntries(
      Object.entries(ROWS).filter(([name]) => name !== 'TombstoneUrl'),
    )
    const { status, stderr } = generate({ ...rows, Mode: { type: 'string', enum: ['major'] } })
    expect(status).toBe(1)
    expect(stderr).toContain('TombstoneUrl')
  })

  it('fails on an enum the name map does not know', () => {
    const { status, stderr } = generate({ ...ROWS, Flavor: { type: 'string', enum: ['red'] } })
    expect(status).toBe(1)
    expect(stderr).toContain('Flavor')
  })

  it('fails on a limits row the document lacks', () => {
    const rows = Object.fromEntries(
      Object.entries(ROWS).filter(([name]) => name !== 'RecordingRow'),
    )
    const { status, stderr } = generate({ ...rows, Mode: { type: 'string', enum: ['major'] } })
    expect(status).toBe(1)
    expect(stderr).toContain('RecordingRow')
  })

  it('fails on a loop schema the document lacks', () => {
    const rows = Object.fromEntries(
      Object.entries(ROWS).filter(([name]) => name !== 'RecordingLoopRow'),
    )
    const { status, stderr } = generate({ ...rows, Mode: { type: 'string', enum: ['major'] } })
    expect(status).toBe(1)
    expect(stderr).toContain('RecordingLoopRow')
  })

  it('emits a ranges object from minimum and maximum, tolerating a field with only a minimum', () => {
    const { text } = generate({ ...ROWS, Mode: { type: 'string', enum: ['major'] } })
    expect(text).toContain(
      [
        'export const RECORDING_RANGES = {',
        '  speed_percent: { min: 50, max: 150 },',
        '  pitch_cents: { min: -1200, max: 1200 },',
        '  trim_start_ms: { min: 0 },',
        '  place_accuracy_m: { min: 0, max: 1000000 },',
        '  isolate_pan_start: { min: -100, max: 100 },',
        '  isolate_pan_end: { min: -100, max: 100 },',
        '  isolate_low_hz: { min: 40, max: 16000 },',
        '  isolate_high_hz: { min: 40, max: 16000 },',
        '} as const',
      ].join('\n'),
    )
    expect(text).toContain(
      'export const LOOP_RANGES = {\n  start_ms: { min: 0 },\n  color: { min: 0, max: 5 },\n} as const',
    )
    expect(text).toContain(
      'export const USER_SETTINGS_RANGES = {\n  tuner_a4_hz: { min: 430, max: 450 },\n} as const',
    )
  })

  it('fails on a ranges schema the document lacks', () => {
    const rows = Object.fromEntries(
      Object.entries(ROWS).filter(([name]) => name !== 'RecordingData'),
    )
    const { status, stderr } = generate({ ...rows, Mode: { type: 'string', enum: ['major'] } })
    expect(status).toBe(1)
    expect(stderr).toContain('RecordingData')
  })

  it('fails on a range field with neither a minimum nor a maximum', () => {
    const rows = {
      ...ROWS,
      RecordingData: {
        properties: {
          ...ROWS.RecordingData.properties,
          trim_start_ms: { type: 'integer' },
        },
      },
    }
    const { status, stderr } = generate({ ...rows, Mode: { type: 'string', enum: ['major'] } })
    expect(status).toBe(1)
    expect(stderr).toContain('trim_start_ms')
  })

  it('publishes an array of enum values as its item cap', () => {
    const rows = {
      ...ROWS,
      TuneRow: {
        properties: {
          ...ROWS.TuneRow.properties,
          modes: {
            anyOf: [
              { type: 'array', maxItems: 4, items: { $ref: '#/components/schemas/Mode' } },
              { type: 'null' },
            ],
          },
        },
      },
    }
    const { text } = generate({ ...rows, Mode: { type: 'string', enum: ['major'] } })
    expect(text).toContain('  modes: 4,')
  })

  it('marks the file as generated', () => {
    const { text } = generate({ ...ROWS, Mode: { type: 'string', enum: ['major'] } })
    expect(text.startsWith('// Generated by scripts/vocabulary.ts')).toBe(true)
  })
})
