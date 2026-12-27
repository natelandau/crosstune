import { describe, expect, test } from 'vitest'
import { TUNE_LIMITS, type Instrument } from '../../../api/vocabulary'
import { foundTune, type FoundTune } from '../foundTune'
import type { ReviewRow } from './reviewModel'
import {
  answeredTuning,
  answerTunings,
  settleTunings,
  tuningChanges,
  type TuningAnswer,
} from './tunings'

const TOO_LONG = 'A'.repeat(TUNE_LIMITS.tuning + 1)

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
  /** The keys of the rows whose tunings wait for the answer. */
  waiting?: string[]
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
    waiting: ['0'],
  },
  {
    name: 'several played instruments have the tuning',
    played: ['violin', 'mandolin'],
    loose: ['AEAE', 'ADAE'],
    rows: [left('AEAE'), placed('violin', 'High Bass (ADAE)')],
    ask: ['violin', 'mandolin'],
    waiting: ['0'],
  },
  {
    name: 'only an instrument that is not played has the tuning',
    played: ['violin'],
    loose: ['gDGCD'],
    rows: [left('gDGCD')],
    ask: ['five_string_banjo'],
    waiting: ['0'],
  },
  {
    name: 'a tuning in words is read for each instrument',
    played: ['tenor_banjo'],
    loose: ['Standard', 'G D-A E'],
    rows: [placed('tenor_banjo', 'Standard (CGDA)'), placed('tenor_banjo', 'Irish (GDAE)')],
  },
  {
    name: 'a tuning that no instrument has waits too, also alone',
    played: ['violin'],
    loose: ['EDAE'],
    rows: [left('EDAE')],
    waiting: ['0'],
  },
  {
    name: 'every tuning that is left is asked about',
    played: [],
    loose: ['EDAE', 'AEAE', 'DAG'],
    rows: [left('EDAE'), left('AEAE'), placed('mountain_dulcimer', 'DAG')],
    assumed: ['mountain_dulcimer'],
    ask: ['violin', 'mandolin'],
    waiting: ['0', '1'],
  },
  {
    name: 'a text too long to be a tuning is not asked about',
    played: [],
    loose: [TOO_LONG],
    rows: [notImported(`Tuning ${TOO_LONG}`)],
  },
]

describe('settleTunings', () => {
  test.each(SETTLE_CASES)(
    '$name',
    ({ played, loose, rows, assumed = [], ask = [], waiting = [] }) => {
      const settled = settleTunings(looseRows(...loose), new Set(played))
      expect(tuningsOf(settled.rows)).toEqual(rows)
      expect(settled).toMatchObject({ assumed, ask, waiting })
    },
  )

  test.each([
    { answer: 'violin' as const, rows: [placed('violin', 'gDGCD')] },
    { answer: 'none' as const, rows: [{ tunings: {}, looseTuning: null, notImported: [] }] },
  ])('a changed answer replaces the instrument with no question: $answer', ({ answer, rows }) => {
    const changed = new Map([['five_string_banjo', answer] as const])
    const settled = settleTunings(looseRows('gDGCD'), new Set(), changed)
    expect(tuningsOf(settled.rows)).toEqual(rows)
    expect(settled.assumed).toEqual(['five_string_banjo'])
  })

  test.each([
    { filled: 'Cross A (AEAE)', loose: 'AEAE', notes: [] },
    { filled: 'ae-ae', loose: 'Cross A', notes: [] },
    { filled: 'EDAE', loose: 'E D A E', notes: [] },
    { filled: 'Cross A (AEAE)', loose: 'GDGD', notes: ['Violin Tuning GDGD'] },
    { filled: 'EDAE', loose: 'AEAE', notes: ['Violin Tuning AEAE'] },
  ])('$filled stays, and $loose beside it is noted only when it differs', (c) => {
    const rows = rowsOf({ tunings: { violin: c.filled }, looseTuning: c.loose })
    const stays = { tunings: { violin: c.filled }, looseTuning: null, notImported: c.notes }
    expect(tuningsOf(answerTunings(rows, 'violin'))).toEqual([stays])
  })

  test('an unchecked row asks nothing and assumes nothing', () => {
    const rows = looseRows('AEAE', 'gDGCD').map((row) => ({ ...row, included: false }))
    expect(settleTunings(rows, new Set())).toMatchObject({ assumed: [], ask: [], waiting: [] })
  })
})

describe('answerTunings', () => {
  const empty = { tunings: {}, looseTuning: null, notImported: [] }

  test.each([
    {
      name: 'an instrument takes its own tunings, and the others as they are written',
      answer: 'violin' as const,
      expected: [
        placed('violin', 'Cross A (AEAE)'),
        placed('violin', 'gDGCD'),
        placed('violin', 'EDAE'),
        notImported(`Tuning ${TOO_LONG}`),
      ],
    },
    {
      name: 'no instrument leaves the tunings out, as the person chose',
      answer: 'none' as const,
      expected: [empty, empty, empty, notImported(`Tuning ${TOO_LONG}`)],
    },
  ])('$name', ({ answer, expected }) => {
    const rows = looseRows('AEAE', 'gDGCD', ' EDAE ', TOO_LONG)
    expect(tuningsOf(answerTunings(rows, answer))).toEqual(expected)
  })
})

describe('answeredTuning', () => {
  const found = (fields: Partial<FoundTune>) => foundTune('Lost Girl', fields)
  const NO_ANSWERS = {
    played: new Set<Instrument>(),
    changedInstruments: new Map<Instrument, TuningAnswer>(),
    tuningAnswer: null,
  }

  test.each([
    {
      name: 'an instrument with no question',
      loose: 'gDGCD',
      answers: {},
      expected: { ...placed('five_string_banjo', 'Sawmill (gDGCD)'), given: 'five_string_banjo' },
    },
    {
      name: 'an instrument changed by the person',
      loose: 'gDGCD',
      answers: { changedInstruments: new Map([['five_string_banjo', 'violin'] as const]) },
      expected: { ...placed('violin', 'gDGCD'), given: 'violin' },
    },
    {
      name: 'the answer to the question',
      loose: 'AEAE',
      answers: { tuningAnswer: 'mandolin' as const },
      expected: { ...placed('mandolin', 'Cross A (AEAE)'), given: 'mandolin' },
    },
    {
      name: 'a question with no answer',
      loose: 'AEAE',
      answers: {},
      expected: { ...left('AEAE'), given: null, isWaiting: true },
    },
  ])('puts the tuning where Add saves it: $name', ({ loose, answers, expected }) => {
    const { tune, given, isWaiting } = answeredTuning(found({ looseTuning: loose }), {
      ...NO_ANSWERS,
      ...answers,
    })
    const { tunings, looseTuning, notImported } = tune
    expect({ tunings, looseTuning, notImported, given, isWaiting }).toEqual({
      isWaiting: false,
      ...expected,
    })
  })

  test('an edit of a capo keeps the note about a tuning that was left out', () => {
    const tune = found({ tunings: { violin: 'EDAE' }, looseTuning: 'AEAE' })
    const answers = { ...NO_ANSWERS, tuningAnswer: 'violin' as const }
    const answered = answeredTuning(tune, answers).tune
    const edited = { ...tune, ...tuningChanges(answered, 'violin', { capo: 2 }) }
    expect(answeredTuning(edited, answers).tune).toMatchObject({
      tunings: { violin: 'EDAE' },
      capos: { violin: 2 },
      looseTuning: null,
      notImported: ['Violin Tuning AEAE'],
    })
  })
})
