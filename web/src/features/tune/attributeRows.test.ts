import { beforeEach, describe, expect, it } from 'vitest'
import type { Instrument } from '../../api/vocabulary'
import { createTune } from '../../commands/tunes'
import type { CrosstuneDb } from '../../db/schema'
import { openTestDb } from '../../test/db'
import { addableDetails, detailRows, propertyButtons } from './attributeRows'
import { NO_INSTRUMENTS } from '../settings/useInstruments'
import { STATUS_LABELS } from '../../constants'
import { DETAIL_LABELS } from './detailFields'
import type { TuneView } from './useTune'

let db: CrosstuneDb

beforeEach(() => {
  db = openTestDb()
})

async function view(
  tune: Partial<Parameters<typeof createTune>[1]> = {},
  user: Partial<Parameters<typeof createTune>[2]> = {},
): Promise<TuneView> {
  const ids = await createTune(
    db,
    { composer_names: [], title: 'Test', ...tune },
    { learned_from_names: [], status: 'learning', ...user },
  )
  const t = (await db.tunes.get(ids.tuneId))!
  const u = (await db.user_tunes.get(ids.userTuneId))!
  return { tune: t, userTune: u, links: [] }
}

const EVERY_DETAIL = {
  tune: {
    key: 'D',
    tune_type: 'Reel',
    time_signature: '2/4',
    part_structure: 'AABB',
    is_crooked: true,
    genre: 'Old-time',
    composer_names: ['Kenny Baker'],
    alternate_titles: ['Love Somebody'],
    modes: ['major', 'minor', 'dorian', 'mixolydian'],
  },
  user: { learned_from_names: ['Henry Reed'], learned_on: '2024-03-05' },
} as const

describe('detailRows', () => {
  it.each([
    // A tune always has a status.
    ['a new tune', {}, {}, ['status']],
    [
      'key, type, and source',
      { key: 'D', tune_type: 'Reel' },
      { learned_from_names: ['Henry Reed'] },
      ['status', 'tune_type', 'key', 'learned_from'],
    ],
    ['parts alone', { part_structure: 'AABB' }, {}, ['status', 'part_structure']],
    ['crooked alone', { is_crooked: true }, {}, ['status', 'is_crooked']],
    [
      'alternate titles alone',
      { alternate_titles: ['Love Somebody'] },
      {},
      ['status', 'alternate_titles'],
    ],
    // The key row shows the first part's mode.
    ['one mode', { modes: ['major'] }, {}, ['status', 'key']],
    ['modes for two parts', { modes: ['major', 'minor'] }, {}, ['status', 'key', 'b_part_mode']],
    // Each instrument's tuning, then its capo, in the instruments order.
    [
      'tunings and capos',
      {
        tunings: {
          guitar: { capo: 2 },
          violin: { tuning: 'GDAE' },
          five_string_banjo: { tuning: 'gDGBD', capo: 5 },
        },
      },
      {},
      [
        'status',
        'tuning:violin',
        'tuning:five_string_banjo',
        'capo:five_string_banjo',
        'tuning:guitar',
        'capo:guitar',
      ],
    ],
    [
      'every field',
      EVERY_DETAIL.tune,
      EVERY_DETAIL.user,
      [
        'status',
        'tune_type',
        'part_structure',
        'is_crooked',
        'key',
        'alternate_titles',
        'time_signature',
        'b_part_mode',
        'c_part_mode',
        'd_part_mode',
        'genre',
        'composer',
        'learned_from',
        'learned_on',
      ],
    ],
  ] as const)('shows only the set fields, in order, for %s', async (_, tune, user, ids) => {
    const rows = detailRows(
      await view(tune as Parameters<typeof view>[0], user as Parameters<typeof view>[1]),
      NO_INSTRUMENTS,
    )
    expect(rows.map((r) => r.id)).toEqual(ids)
  })

  it.each([
    ['an instrument played', {}, ['violin'], [['tuning:violin', null]]],
    [
      'an instrument played, beside one that is set',
      { guitar: { tuning: 'DADGAD' } },
      ['violin', 'guitar'],
      [
        ['tuning:violin', null],
        ['tuning:guitar', 'DADGAD'],
      ],
    ],
    [
      'an instrument that holds only a capo',
      { guitar: { capo: 2 } },
      [],
      [
        ['tuning:guitar', null],
        ['capo:guitar', '2'],
      ],
    ],
  ] as const)('shows the unset tuning of %s', async (_, tunings, played, want) => {
    const rows = detailRows(await view({ tunings }), new Set(played))
    expect(rows.slice(1).map(({ id, text }) => [id, text])).toEqual(want)
  })

  it("reads each part's mode from its place", async () => {
    const rows = detailRows(await view({ modes: ['major', 'minor', 'dorian'] }), NO_INSTRUMENTS)
    expect(rows.map(({ id, text }) => ({ id, text }))).toEqual([
      { id: 'status', text: STATUS_LABELS.learning },
      { id: 'key', text: 'major' },
      { id: 'b_part_mode', text: 'minor' },
      { id: 'c_part_mode', text: 'dorian' },
    ])
  })

  it.each([
    [
      'a tuning',
      { tunings: { guitar: { tuning: 'DADGAD', capo: 2 } } },
      'tuning:guitar',
      'DADGAD',
      'tuning:guitar',
    ],
    [
      'a capo, by its fret',
      { tunings: { guitar: { tuning: 'DADGAD', capo: 2 } } },
      'capo:guitar',
      '2',
      'tuning:guitar',
    ],
    ['the parts', { part_structure: 'AABB' }, 'part_structure', 'AABB', 'part_structure'],
    ['the time signature', { time_signature: '2/4' }, 'time_signature', '2/4', 'time_signature'],
    ['the genre', { genre: 'Old-time' }, 'genre', 'Old-time', 'genre'],
    ['a part mode', { modes: ['major', 'minor'] }, 'b_part_mode', 'minor', 'b_part_mode'],
    [
      'crooked, by its name',
      { is_crooked: true },
      'is_crooked',
      DETAIL_LABELS.is_crooked,
      'is_crooked',
    ],
  ] as const)('shows %s and opens its menu', async (_, tune, id, text, menu) => {
    const rows = detailRows(await view(tune as Parameters<typeof view>[0]), NO_INSTRUMENTS)
    expect(rows.find((r) => r.id === id)).toMatchObject({ kind: 'menu', text, menu })
  })

  it.each<[string, Parameters<typeof view>[0], string, string]>([
    ['a key with its mode', { key: 'D', modes: ['dorian'] }, 'key', 'D dorian'],
    ['a key with no named mode', { key: 'D', modes: ['other'] }, 'key', 'D'],
    [
      'alternate titles',
      { alternate_titles: ['Love Somebody', 'Hop High'] },
      'alternate_titles',
      'Love Somebody, Hop High',
    ],
  ])('shows %s and opens its editor', async (_, tune, id, text) => {
    const rows = detailRows(await view(tune), NO_INSTRUMENTS)
    expect(rows.find((r) => r.id === id)).toMatchObject({ kind: 'editor', text })
  })

  it('shows composer and learned from as their names', async () => {
    const rows = detailRows(
      await view(
        { composer_names: ['Ed Haley', 'Kenny Baker'] },
        { learned_from_names: ['Henry Reed'] },
      ),
      NO_INSTRUMENTS,
    )
    expect(rows.find((r) => r.id === 'composer')).toMatchObject({
      kind: 'editor',
      names: ['Ed Haley', 'Kenny Baker'],
    })
    expect(rows.find((r) => r.id === 'learned_from')).toMatchObject({
      kind: 'editor',
      names: ['Henry Reed'],
    })
  })

  it('formats the learned-on date', async () => {
    const rows = detailRows(await view({}, { learned_on: '2024-03-05' }), NO_INSTRUMENTS)
    expect(rows.find((r) => r.id === 'learned_on')?.text).toBe('Mar 5, 2024')
  })

  it('names an unplayed banjo in full beside the one the musician plays', async () => {
    const tunings = {
      five_string_banjo: { tuning: 'Sawmill (gDGCD)', capo: 2 },
      tenor_banjo: { tuning: 'Irish (GDAE)' },
    }
    const rows = detailRows(await view({ tunings }), new Set<Instrument>(['five_string_banjo']))
    expect(rows.map((row) => row.label)).toEqual([
      expect.any(String),
      'Banjo Tuning',
      'Banjo Capo',
      'Tenor Banjo Tuning',
    ])
  })
})

describe('addableDetails', () => {
  const LATER = ['time_signature', 'genre', 'composer', 'learned_from', 'learned_on']
  it.each([
    [
      'a new tune',
      {},
      {},
      ['tune_type', 'part_structure', 'is_crooked', 'key', 'alternate_titles', ...LATER],
    ],
    ['a tune with every field set', EVERY_DETAIL.tune, EVERY_DETAIL.user, []],
    [
      'a tune with some set',
      { tune_type: 'Reel', genre: 'Old-time', composer_names: ['Kenny Baker'] },
      { learned_on: '2024-03-05' },
      ['part_structure', 'is_crooked', 'key', 'alternate_titles', 'time_signature', 'learned_from'],
    ],
    // Modes are stored in part order, so only the next part's mode can be added.
    [
      'a tune with one mode',
      { ...EVERY_DETAIL.tune, time_signature: undefined, modes: ['major'] },
      EVERY_DETAIL.user,
      ['time_signature', 'b_part_mode'],
    ],
    [
      'a tune with modes for two parts',
      { ...EVERY_DETAIL.tune, modes: ['major', 'minor'] },
      EVERY_DETAIL.user,
      ['c_part_mode'],
    ],
    [
      'a tune whose unknown modes fill the parts',
      { ...EVERY_DETAIL.tune, modes: ['major', 'lydian', 'lydian', 'lydian'] },
      EVERY_DETAIL.user,
      [],
    ],
  ] as const)('lists only the empty fields, in order, for %s', async (_, tune, user, ids) => {
    expect(
      addableDetails(
        await view(tune as Parameters<typeof view>[0], user as Parameters<typeof view>[1]),
      ),
    ).toEqual(ids)
  })
})

describe('propertyButtons', () => {
  const plays = (...instruments: Instrument[]) => new Set(instruments)
  const STATUS = { id: 'status', isEmpty: false }

  it.each([
    // Type, time signature, and genre show only when set; parts and crooked never show.
    [
      'a violin and banjo player with nothing set',
      {},
      plays('violin', 'five_string_banjo'),
      [
        STATUS,
        { id: 'tuning:violin', isEmpty: true },
        { id: 'tuning:five_string_banjo', isEmpty: true },
      ],
    ],
    [
      'a violin player with every facet set',
      {
        tune_type: 'Reel',
        time_signature: '2/4',
        genre: 'Old-time',
        part_structure: 'AABB',
        is_crooked: true,
        tunings: { violin: { tuning: 'GDAE' } },
      },
      plays('violin'),
      [
        STATUS,
        { id: 'tune_type', isEmpty: false },
        { id: 'time_signature', isEmpty: false },
        { id: 'genre', isEmpty: false },
        { id: 'tuning:violin', isEmpty: false },
      ],
    ],
    [
      'a violin player with only a genre set',
      { genre: 'Irish' },
      plays('violin'),
      [STATUS, { id: 'genre', isEmpty: false }, { id: 'tuning:violin', isEmpty: true }],
    ],
    [
      'a violin player whose tune holds a banjo tuning',
      { tunings: { five_string_banjo: { tuning: 'gDGBD' } } },
      plays('violin'),
      [
        STATUS,
        { id: 'tuning:violin', isEmpty: true },
        { id: 'tuning:five_string_banjo', isEmpty: false },
      ],
    ],
    [
      'a guitar player whose tune holds a violin capo, in the instruments order',
      { tunings: { violin: { capo: 2 } } },
      plays('guitar'),
      [STATUS, { id: 'tuning:violin', isEmpty: false }, { id: 'tuning:guitar', isEmpty: true }],
    ],
    [
      'a player of no instrument whose tune holds a mandolin tuning',
      { tunings: { mandolin: { tuning: 'GDAE' } } },
      plays(),
      [STATUS, { id: 'tuning:mandolin', isEmpty: false }],
    ],
  ] as const)(
    'shows the set facets, then each tuning, on a new tune for %s',
    async (_, tune, instruments, want) => {
      const buttons = propertyButtons(await view(tune as Parameters<typeof view>[0]), instruments, {
        offersEmptyTunings: true,
      })
      expect(buttons.map(({ id, value }) => ({ id, isEmpty: value === null }))).toEqual(want)
    },
  )

  it.each([
    ['the type', { tune_type: 'Reel', time_signature: '2/4' }, 'tune_type', 'Reel'],
    ['the time signature', { tune_type: 'Reel', time_signature: '2/4' }, 'time_signature', '2/4'],
    ['the genre', { genre: 'Old-time' }, 'genre', 'Old-time'],
    ['a capo alone', { tunings: { violin: { capo: 2 } } }, 'tuning:violin', 'Capo 2'],
    [
      'a tuning with its capo',
      { tunings: { violin: { tuning: 'Open G (gDGBD)', capo: 2 } } },
      'tuning:violin',
      'Open G (gDGBD), capo 2',
    ],
  ] as const)('writes %s', async (_, tune, id, value) => {
    const buttons = propertyButtons(
      await view(tune as Parameters<typeof view>[0]),
      new Set(['violin']),
      { offersEmptyTunings: false },
    )
    expect(buttons.find((b) => b.id === id)?.value).toBe(value)
  })

  it('shows only the set tunings once a tune is no longer new', async () => {
    const buttons = propertyButtons(
      await view({ tunings: { guitar: { tuning: 'DADGAD' } } }),
      plays('violin', 'guitar'),
      { offersEmptyTunings: false },
    )
    expect(buttons.map(({ id }) => id)).toEqual(['status', 'tuning:guitar'])
  })

  it.each([
    ['the one instrument played', plays('violin'), false],
    ['one of two instruments played', plays('violin', 'mandolin'), true],
    ['an instrument not played', plays('guitar'), true],
    ['no instrument played', plays(), true],
  ])('names the instrument of a lone tuning as needed for %s', async (_, played, named) => {
    const buttons = propertyButtons(
      await view({ tunings: { violin: { tuning: 'GDAE' } } }),
      played,
      { offersEmptyTunings: false },
    )
    expect(buttons.at(-1)?.namesInstrument).toBe(named)
  })
})
