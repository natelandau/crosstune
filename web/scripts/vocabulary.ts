#!/usr/bin/env node
// Writes the client's copy of every value and limit the API validates, from the
// committed OpenAPI document. Run by `just contract`; CI fails when the output is stale.
//
//   node scripts/vocabulary.ts ../api/openapi.json src/api/vocabulary.ts

import { readFileSync, writeFileSync } from 'node:fs'

/** The parts of an OpenAPI schema object this script reads. */
interface Schema {
  type?: string
  const?: unknown
  enum?: unknown[]
  minimum?: number
  maximum?: number
  maxLength?: number
  maxItems?: number
  anyOf?: Schema[]
  items?: Schema
  properties?: Record<string, Schema>
  required?: string[]
  $ref?: string
}

interface OpenApiDocument {
  components?: { schemas?: Record<string, Schema> }
}

// Enum schema name -> exported array name. A schema missing here fails the run on
// purpose, so a new list gets a deliberate client name rather than an invented one.
const ARRAY_NAMES: Record<string, string> = {
  Instrument: 'INSTRUMENTS',
  TuneStatus: 'STATUSES',
  Mode: 'MODES',
  TimeSignature: 'TIME_SIGNATURES',
  Provider: 'PROVIDERS',
  AudioQuality: 'AUDIO_QUALITIES',
  PlayFirst: 'PLAY_FIRST',
  RecordingOrigin: 'RECORDING_ORIGINS',
  PlaceOrigin: 'PLACE_ORIGINS',
  PlaceKind: 'PLACE_KINDS',
  RecordingPrecision: 'RECORDING_PRECISIONS',
  RecordingSource: 'RECORDING_SOURCES',
  RecordingState: 'RECORDING_STATES',
  SearchStatus: 'SEARCH_STATUSES',
  ScanState: 'SCAN_STATES',
  PlayContext: 'PLAY_CONTEXTS',
  ScanViewContext: 'SCAN_VIEW_CONTEXTS',
  GrantSource: 'GRANT_SOURCES',
  WithdrawalRefusal: 'WITHDRAWAL_REFUSALS',
  IsolateEffect: 'ISOLATE_EFFECTS',
  ImportReadFailure: 'IMPORT_READ_FAILURES',
}

// Exported limits object -> the row schemas whose string limits it gathers. A tune and
// its user row are one form to the client, so their limits are one object. A row missing
// from the document fails the run, so a renamed schema cannot empty a limits object.
const LIMIT_OBJECTS: Record<string, string[]> = {
  TUNE_LIMITS: ['TuneRow', 'UserTuneRow', 'InstrumentTuning'],
  LIST_LIMITS: ['ListRow'],
  LINK_LIMITS: ['RecordingLinkRow'],
  RECORDING_LIMITS: ['RecordingRow'],
  LOOP_LIMITS: ['RecordingLoopRow'],
  PLACE_LIMITS: ['PlaceRow'],
}

// Exported ranges object -> the schema and fields it reads minimum/maximum from. A
// field missing its range fails the run, so the client's own range is never silently
// narrower or wider than what the API actually enforces.
const RANGE_OBJECTS: Record<string, { schema: string; fields: string[] }> = {
  RECORDING_RANGES: {
    schema: 'RecordingData',
    fields: [
      'speed_percent',
      'pitch_cents',
      'trim_start_ms',
      'place_accuracy_m',
      'isolate_pan_start',
      'isolate_pan_end',
      'isolate_low_hz',
      'isolate_high_hz',
    ],
  },
  LOOP_RANGES: { schema: 'RecordingLoopRow', fields: ['start_ms', 'color'] },
  USER_SETTINGS_RANGES: { schema: 'UserSettingsRow', fields: ['tuner_a4_hz'] },
}

// Constant schema name -> exported constant name, for a fixed value the client compares
// against: a string, an integer, a list of strings, or a list of objects. A schema missing
// from the document fails the run, so a renamed schema cannot leave the client without its
// value. A list of objects also exports its item schema's name as the type of one item.
const CONSTANT_NAMES: Record<string, string> = {
  TombstoneUrl: 'TOMBSTONE_URL',
  MaxCascadedRows: 'MAX_CASCADED_ROWS',
  CascadingTables: 'CASCADING_TABLES',
  CascadeEdges: 'CASCADE_EDGES',
  ViolinTunings: 'VIOLIN_TUNINGS',
}

/** A number field's minimum and/or maximum, directly or under anyOf. */
function rangeOf(property: Schema): { min?: number; max?: number } {
  const candidates = [property, ...(property.anyOf ?? [])]
  const range: { min?: number; max?: number } = {}
  for (const candidate of candidates) {
    if (typeof candidate.minimum === 'number') range.min = candidate.minimum
    if (typeof candidate.maximum === 'number') range.max = candidate.maximum
  }
  return range
}

/** A string's max length, directly, under anyOf, or on its array items; else an array's max items. */
function limitOf(property: Schema): number | undefined {
  const candidates = [property, ...(property.anyOf ?? []), property.items ?? {}]
  const text = candidates.find((c) => c.type === 'string' && Number.isInteger(c.maxLength))
  if (text) return text.maxLength
  const list = [property, ...(property.anyOf ?? [])].find(
    (c) => c.type === 'array' && Number.isInteger(c.maxItems),
  )
  return list?.maxItems
}

/** An array's max items when its items also carry a length, which `limitOf` reports instead. */
function countOf(property: Schema): number | undefined {
  const itemLength = Number.isInteger(property.items?.maxLength)
  return itemLength && Number.isInteger(property.maxItems) ? property.maxItems : undefined
}

function quote(value: unknown): string {
  return `'${String(value).replace(/\\/g, '\\\\').replace(/'/g, "\\'")}'`
}

/** A constant schema's value as TypeScript source, or undefined for a value of another kind. */
function constantSource(value: unknown): string | undefined {
  if (typeof value === 'string') return quote(value)
  if (Number.isInteger(value)) return String(value)
  if (Array.isArray(value) && value.every((item) => typeof item === 'string')) {
    return `[${value.map(quote).join(', ')}] as const`
  }
  return undefined
}

function isObject(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value)
}

/** A list of objects as TypeScript lines, keys in the item schema's `required` order. */
function objectListLines(
  constantName: string,
  value: Record<string, unknown>[],
  schemaName: string,
  schemas: Record<string, Schema>,
): string[] {
  const itemName = schemas[schemaName]?.items?.$ref?.split('/').pop()
  const keys = itemName ? schemas[itemName]?.required : undefined
  if (!itemName || !keys) {
    throw new Error(
      `${schemaName} items name schema ${itemName ?? '(none)'}, which the document lacks or gives no required keys`,
    )
  }
  const items = value.map((item) => {
    const fields = keys.map((key) => {
      const field = item[key]
      if (typeof field !== 'string' && !Number.isInteger(field)) {
        throw new Error(
          `${schemaName} item has ${key} ${JSON.stringify(field)}; expected a string or integer`,
        )
      }
      return `${key}: ${typeof field === 'string' ? quote(field) : String(field)}`
    })
    return `  { ${fields.join(', ')} },`
  })
  return [
    `export const ${constantName} = [`,
    ...items,
    '] as const',
    `export type ${itemName} = (typeof ${constantName})[number]`,
  ]
}

export function render(doc: OpenApiDocument): string {
  const schemas = doc.components?.schemas ?? {}
  const lines = [
    '// Generated by scripts/vocabulary.ts from api/openapi.json. Do not edit.',
    '// The API is the source of every value and limit here; see api/src/crosstune/vocabulary.py.',
    '',
  ]
  for (const [name, schema] of Object.entries(schemas)) {
    if (schema.type !== 'string' || !Array.isArray(schema.enum)) continue
    const arrayName = ARRAY_NAMES[name]
    if (!arrayName) throw new Error(`No client name for enum schema ${name}; add it to ARRAY_NAMES`)
    lines.push(
      `export const ${arrayName} = [${schema.enum.map(quote).join(', ')}] as const`,
      `export type ${name} = (typeof ${arrayName})[number]`,
      '',
    )
  }
  for (const [schemaName, constantName] of Object.entries(CONSTANT_NAMES)) {
    const value = schemas[schemaName]?.const
    if (Array.isArray(value) && value.length > 0 && value.every(isObject)) {
      lines.push(...objectListLines(constantName, value, schemaName, schemas), '')
      continue
    }
    const source = constantSource(value)
    if (source === undefined) {
      throw new Error(`No constant schema ${schemaName}; update CONSTANT_NAMES`)
    }
    lines.push(`export const ${constantName} = ${source}`, '')
  }
  for (const [objectName, rows] of Object.entries(LIMIT_OBJECTS)) {
    lines.push(`export const ${objectName} = {`)
    for (const row of rows) {
      const properties = schemas[row]?.properties
      if (!properties)
        throw new Error(`No row schema ${row} for ${objectName}; update LIMIT_OBJECTS`)
      for (const [field, property] of Object.entries(properties)) {
        const limit = limitOf(property)
        if (limit !== undefined) lines.push(`  ${field}: ${limit},`)
        const count = countOf(property)
        if (count !== undefined) lines.push(`  ${field}_count: ${count},`)
      }
    }
    lines.push('} as const', '')
  }
  for (const [objectName, { schema: schemaName, fields }] of Object.entries(RANGE_OBJECTS)) {
    const schema = schemas[schemaName]
    if (!schema) throw new Error(`No schema ${schemaName} for ${objectName}; update RANGE_OBJECTS`)
    lines.push(`export const ${objectName} = {`)
    for (const field of fields) {
      const property = schema.properties?.[field]
      if (!property) throw new Error(`No property ${schemaName}.${field} for ${objectName}`)
      const range = rangeOf(property)
      if (range.min === undefined && range.max === undefined) {
        throw new Error(`No range on ${schemaName}.${field} for ${objectName}`)
      }
      const parts = Object.entries(range).map(([bound, value]) => `${bound}: ${value}`)
      lines.push(`  ${field}: { ${parts.join(', ')} },`)
    }
    lines.push('} as const', '')
  }
  return lines.join('\n')
}

const [input, output] = process.argv.slice(2)
if (input && output) {
  try {
    writeFileSync(output, render(JSON.parse(readFileSync(input, 'utf8'))))
  } catch (error) {
    console.error(error instanceof Error ? error.message : String(error))
    process.exit(1)
  }
}
