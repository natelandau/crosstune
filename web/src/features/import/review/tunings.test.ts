import { describe, expect, test } from 'vitest'
import type { Instrument } from '../../../api/vocabulary'
import { foundTune, type FoundTune } from '../foundTune'
import type { ReviewRow } from './reviewModel'
import { answerTunings, settleTunings } from './tunings'

const rowsOf = (...tunes: Partial<FoundTune>[]): ReviewRow[] =>
  tunes.map((fields, i) => ({
    key: String(i),
    tune: foundTune('Lost Girl', fields),
    included: true,
    shortened: false,
  }))

const looseRows = (...tunings: string[]) =>
  rowsOf(...tunings.map((looseTuning) => ({ looseTuning })))

const tuningsOf = (rows: ReviewRow[]) =>
  rows.map(({ tune: { tunings, looseTuning, notImported } }) => ({
    tunings,
    looseTuning,
    notImported,
  }))

const placed = (instrument: Instrument, tuning: string) => ({
  tunings: { [instrument]: tuning },
  looseTuning: null,
  notImported: [],
})
const left = (looseTuning: string) => ({ tunings: {}, looseTuning, notImported: [] })
const notImported = (note: string) => ({ tunings: {}, looseTuning: null, notImported: [note] })

interface SettleCase {
  name: string
  played: Instrument[]
  loose: string[]
  rows: ReturnType<typeof tuningsOf>
  assumed?: Instrument[]
  ask?: Instrument[]
}

const SETTLE_CASES: SettleCase[] = [
  {
    name: 'one played instrument has the tuning',
    played: ['mandolin', 'guitar'],
    loose: ['AEAE', 'dadgbe'],
    rows: [placed('mandolin', 'Cross A (AEAE)'), placed('guitar', 'Drop D (DADGBE)')],
  },
  {
    name: 'no instrument is played and only one has the tuning',
    played: [],
    loose: ['gDGCD'],
    rows: [placed('five_string_banjo', 'Sawmill (gDGCD)')],
    assumed: ['five_string_banjo'],
  },
  {
    name: 'no instrument is played and each tuning has its own instrument',
    played: [],
    loose: ['gDGCD', 'AEAC#'],
    rows: [placed('five_string_banjo', 'Sawmill (gDGCD)'), placed('violin', 'Calico (AEAC#)')],
    assumed: ['violin', 'five_string_banjo'],
  },
  {
    name: 'no instrument is played and several have the tuning',
    played: [],
    loose: ['AEAE', 'gDGCD'],
    rows: [left('AEAE'), placed('five_string_banjo', 'Sawmill (gDGCD)')],
    assumed: ['five_string_banjo'],
    ask: ['violin', 'mandolin'],
  },
  {
    name: 'several played instruments have the tuning',
    played: ['violin', 'mandolin'],
    loose: ['AEAE', 'ADAE'],
    rows: [left('AEAE'), placed('violin', 'High Bass (ADAE)')],
    ask: ['violin', 'mandolin'],
  },
  {
    name: 'only an instrument that is not played has the tuning',
    played: ['violin'],
    loose: ['gDGCD'],
    rows: [left('gDGCD')],
    ask: ['five_string_banjo'],
  },
  {
    name: 'a tuning in words is read for each instrument',
    played: ['tenor_banjo'],
    loose: ['Standard', 'G D-A E'],
    rows: [placed('tenor_banjo', 'Standard (CGDA)'), placed('tenor_banjo', 'Irish (GDAE)')],
  },
  {
    name: 'a tuning that no instrument has is not asked about',
    played: [],
    loose: ['EDAE', 'Dad'],
    rows: [notImported('Tuning EDAE'), notImported('Tuning Dad')],
  },
]

describe('settleTunings', () => {
  test.each(SETTLE_CASES)('$name', ({ played, loose, rows, assumed = [], ask = [] }) => {
    const settled = settleTunings(looseRows(...loose), new Set(played))
    expect(tuningsOf(settled.rows)).toEqual(rows)
    expect(settled.assumed).toEqual(assumed)
    expect(settled.ask).toEqual(ask)
  })

  test('a filled tuning stays and the one without an instrument is not imported', () => {
    const rows = rowsOf({ tunings: { violin: 'Cross A (AEAE)' }, looseTuning: 'GDGD' })
    expect(tuningsOf(settleTunings(rows, new Set<Instrument>(['violin'])).rows)).toEqual([
      {
        tunings: { violin: 'Cross A (AEAE)' },
        looseTuning: null,
        notImported: ['Violin Tuning GDGD'],
      },
    ])
  })

  test('an unchecked row asks nothing and assumes nothing', () => {
    const rows = looseRows('AEAE', 'gDGCD').map((row) => ({ ...row, included: false }))
    expect(settleTunings(rows, new Set())).toMatchObject({ assumed: [], ask: [] })
  })
})

describe('answerTunings', () => {
  test.each([
    {
      name: 'an instrument takes the tunings it has, and the others are not imported',
      answer: 'violin' as const,
      expected: [placed('violin', 'Cross A (AEAE)'), notImported('Violin Tuning gDGCD')],
    },
    {
      name: 'no instrument leaves the tunings out, as the person chose',
      answer: 'none' as const,
      expected: [
        { tunings: {}, looseTuning: null, notImported: [] },
        { tunings: {}, looseTuning: null, notImported: [] },
      ],
    },
  ])('$name', ({ answer, expected }) => {
    expect(tuningsOf(answerTunings(looseRows('AEAE', 'gDGCD'), answer))).toEqual(expected)
  })
})
