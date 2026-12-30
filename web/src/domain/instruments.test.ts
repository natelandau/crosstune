import { describe, expect, it } from 'vitest'
import type { Instrument } from '../api/vocabulary'
import {
  byTuningKey,
  capoLabel,
  instrumentName,
  instrumentsFrom,
  isTuningKey,
  playedTuningParts,
  setTuning,
  TUNING_KEYS,
  tuningDisplay,
  tuningEntry,
  tuningInstruments,
  tuningKeyInstrument,
  tuningLabel,
  tuningPartText,
  tuningSummary,
} from './instruments'

const played = (...instruments: Instrument[]) => new Set<Instrument>(instruments)

const row = {
  id: 's',
  created_at: 't',
  updated_at: 't',
  deleted_at: null,
  server_seq: 0,
  instruments: ['five_string_banjo', 'kazoo'],
  audio_quality: 'standard',
  play_first: 'recordings',
  new_tune_genre: null,
  new_tune_status: 'want_to_learn',
  tuner_a4_hz: 440,
  ai_photos_allowed: false,
  ai_text_allowed: false,
}

describe('instrumentsFrom', () => {
  it('is empty when there is no row or the row is tombstoned', () => {
    expect(instrumentsFrom(undefined)).toEqual(played())
    expect(instrumentsFrom(null)).toEqual(played())
    expect(instrumentsFrom({ ...row, deleted_at: 't' })).toEqual(played())
  })

  it('keeps only instruments this client knows', () => {
    expect([...instrumentsFrom(row)]).toEqual(['five_string_banjo'])
  })

  it('treats a retired banjo value as unknown', () => {
    expect([...instrumentsFrom({ ...row, instruments: ['banjo'] })]).toEqual([])
  })

  it('is empty when instruments is not an array', () => {
    expect(instrumentsFrom({ ...row, instruments: 'violin' } as never)).toEqual(played())
  })
})

describe('tuningInstruments', () => {
  it('lists played instruments in vocabulary order', () => {
    expect(tuningInstruments(played('guitar', 'violin'), null)).toEqual(['violin', 'guitar'])
    expect(tuningInstruments(played(), null)).toEqual([])
  })

  it('also lists an instrument the tune holds a tuning or a capo for', () => {
    const tune = { tunings: { bouzouki: { tuning: 'GDAD' }, guitar: { capo: 3 } } }
    expect(tuningInstruments(played('violin'), tune)).toEqual(['violin', 'guitar', 'bouzouki'])
  })

  it('ignores an instrument key this client does not know', () => {
    expect(tuningInstruments(played(), { tunings: { hardanger: { tuning: 'x' } } })).toEqual([])
  })
})

describe('tuning keys', () => {
  it('names one key per instrument and reads each back', () => {
    expect(TUNING_KEYS).toHaveLength(7)
    expect(TUNING_KEYS[0]).toBe('tuning:violin')
    expect(tuningKeyInstrument('tuning:tenor_banjo')).toBe('tenor_banjo')
    expect(isTuningKey('tuning:guitar')).toBe(true)
  })

  it('refuses a key for an instrument this client does not know, or a column', () => {
    expect(tuningKeyInstrument('tuning:hardanger')).toBeUndefined()
    expect(isTuningKey('violin_tuning')).toBe(false)
    expect(isTuningKey('key')).toBe(false)
  })

  it('builds one value per key', () => {
    expect(byTuningKey((instrument) => instrument)['tuning:guitar']).toBe('guitar')
    expect(Object.keys(byTuningKey(() => 'all'))).toEqual(TUNING_KEYS)
  })
})

describe('tuningEntry', () => {
  it('reads a missing or malformed entry as empty', () => {
    expect(tuningEntry(undefined, 'violin')).toEqual({ tuning: null, capo: null })
    expect(tuningEntry({ violin: 'AEAE' }, 'violin')).toEqual({ tuning: null, capo: null })
    expect(tuningEntry({ guitar: { tuning: 'DADGAD', capo: 2 } }, 'guitar')).toEqual({
      tuning: 'DADGAD',
      capo: 2,
    })
  })
})

describe('setTuning', () => {
  it('sets one instrument compactly and keeps every other key, known or not', () => {
    const before = { hardanger: { tuning: 'x' }, guitar: { tuning: 'DADGAD', capo: 2 } }
    expect(setTuning(before, 'violin', { tuning: 'Cross A (AEAE)' })).toEqual({
      hardanger: { tuning: 'x' },
      guitar: { tuning: 'DADGAD', capo: 2 },
      violin: { tuning: 'Cross A (AEAE)' },
    })
  })

  it('keeps the capo when only the tuning changes, and the tuning when only the capo does', () => {
    const before = { guitar: { tuning: 'DADGAD', capo: 2 } }
    expect(setTuning(before, 'guitar', { tuning: 'Drop D (DADGBE)' })).toEqual({
      guitar: { tuning: 'Drop D (DADGBE)', capo: 2 },
    })
    expect(setTuning(before, 'guitar', { capo: null })).toEqual({ guitar: { tuning: 'DADGAD' } })
  })

  it('keeps a capo with no tuning', () => {
    expect(setTuning({}, 'guitar', { capo: 3 })).toEqual({ guitar: { capo: 3 } })
  })

  it('drops an entry left with no tuning and no capo', () => {
    expect(setTuning({ violin: { tuning: 'AEAE' } }, 'violin', { tuning: null })).toEqual({})
  })

  it('never writes a capo key for an instrument without one', () => {
    expect(setTuning({}, 'violin', { tuning: 'AEAE', capo: 2 })).toEqual({
      violin: { tuning: 'AEAE' },
    })
    expect(setTuning({}, 'violin', { capo: 2 })).toEqual({})
  })

  it('does not change its input', () => {
    const before = { violin: { tuning: 'AEAE' } }
    setTuning(before, 'violin', { tuning: null })
    expect(before).toEqual({ violin: { tuning: 'AEAE' } })
  })
})

describe('tuningSummary', () => {
  it('leaves a standard tuning with no capo unsaid', () => {
    expect(tuningSummary('violin', { violin: { tuning: 'Standard (GDAE)' } })).toBeNull()
    expect(
      tuningSummary('five_string_banjo', { five_string_banjo: { tuning: 'Open G (gDGBD)' } }),
    ).toBeNull()
  })

  it('shows a standard tuning with a capo', () => {
    expect(
      tuningSummary('five_string_banjo', {
        five_string_banjo: { tuning: 'Open G (gDGBD)', capo: 2 },
      }),
    ).toBe('Open G (gDGBD), capo 2')
  })

  it('shows a capo alone', () => {
    expect(tuningSummary('guitar', { guitar: { capo: 3 } })).toBe('Capo 3')
  })

  it('always shows a tuning for an instrument with no standard', () => {
    expect(tuningSummary('tenor_banjo', { tenor_banjo: { tuning: 'Irish (GDAE)' } })).toBe(
      'Irish (GDAE)',
    )
  })

  it('shows nothing for an instrument with no entry', () => {
    expect(tuningSummary('guitar', {})).toBeNull()
  })
})

describe('tuningDisplay', () => {
  it('shows a standard tuning on the tune screen', () => {
    expect(tuningDisplay('violin', { violin: { tuning: 'Standard (GDAE)' } })).toBe(
      'Standard (GDAE)',
    )
  })

  it('labels the tuning with its instrument when asked, as the tune screen always does', () => {
    expect(
      tuningDisplay(
        'violin',
        { violin: { tuning: 'Standard (GDAE)' } },
        { namedFor: played('violin') },
      ),
    ).toBe('Violin: Standard (GDAE)')
  })
})

describe('instrumentName', () => {
  it.each([
    ['the 5-string only', played('violin', 'five_string_banjo'), 'Banjo', 'Tenor Banjo'],
    ['the tenor only', played('violin', 'tenor_banjo'), '5\u2011String Banjo', 'Banjo'],
    ['both', played('five_string_banjo', 'tenor_banjo'), '5\u2011String Banjo', 'Tenor Banjo'],
    ['neither', played('violin'), '5\u2011String Banjo', 'Tenor Banjo'],
  ])('names each banjo for a player of %s', (_, instruments, fiveString, tenor) => {
    expect(instrumentName('five_string_banjo', instruments)).toBe(fiveString)
    expect(instrumentName('tenor_banjo', instruments)).toBe(tenor)
    expect(instrumentName('violin', instruments)).toBe('Violin')
  })
})

it('names each tuning and capo after its instrument', () => {
  expect(tuningLabel('five_string_banjo', played('five_string_banjo'))).toBe('Banjo Tuning')
  expect(capoLabel('guitar', played('guitar'))).toBe('Guitar Capo')
})

describe('playedTuningParts', () => {
  const tunings = {
    violin: { tuning: 'Cross A (AEAE)' },
    five_string_banjo: { tuning: 'Open G (gDGBD)', capo: 2 },
  }

  it.each([
    [
      'names no instrument for a player of one',
      played('violin'),
      { violin: { tuning: 'GDAD' } },
      ['GDAD'],
    ],
    [
      'names each instrument for a player of several',
      played('violin', 'five_string_banjo'),
      tunings,
      ['Violin: Cross A (AEAE)', 'Banjo: Open G (gDGBD), capo 2'],
    ],
    [
      'leaves out an instrument not played',
      played('five_string_banjo'),
      { violin: { tuning: 'GDAD' } },
      [],
    ],
    [
      'says a standard tuning when asked to',
      played('violin'),
      { violin: { tuning: 'Standard (GDAE)' } },
      ['Standard (GDAE)'],
    ],
    ['ignores an empty tuning', played('violin'), { violin: { tuning: '' } }, []],
    [
      'ignores an entry it cannot read',
      played('violin'),
      { violin: 'AEAE', hardanger: { tuning: 'x' } },
      [],
    ],
  ])('%s', (_, instruments, stored, parts) => {
    const shown = playedTuningParts(stored, instruments, { withStandard: true })
    expect(shown.map(tuningPartText)).toEqual(parts)
  })
})
