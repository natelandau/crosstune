import { describe, expect, it } from 'vitest'
import { TUNE_LIMITS, type Mode } from '../../api/vocabulary'
import { tuneRow, userTuneRow } from '../../test/rows'
import { YEAR_FORMAT } from '../../ui/partialDate'
import {
  canAddPartMode,
  emptyValues,
  inputsFromValues,
  LEARNED_ON_INCOMPLETE,
  learnedOnError,
  learnedOnRefusedPart,
  learnedOnParts,
  learnedOnText,
  modeRows,
  partModeChanged,
  timeSignatureChanged,
  typeChanged,
  valuesFromRows,
  type TuneFormValues,
} from './tuneFormValues'

describe('tuneFormValues', () => {
  it('starts a new tune as want to learn in 4/4', () => {
    expect(emptyValues()).toMatchObject({
      status: 'want_to_learn',
      time_signature: '4/4',
      title: '',
    })
  })

  it('round-trips a tune and trims, splits, and nulls blanks on the way out', () => {
    const tune = tuneRow('s1', "Soldier's Joy", {
      key: 'D',
      alternate_titles: ['Joy'],
      modes: ['major'],
    })
    const userTune = userTuneRow('u1', 's1', { status: 'known', notes: '  ' })
    const values = valuesFromRows(tune, userTune)
    expect(values).toMatchObject({
      title: "Soldier's Joy",
      key: 'D',
      alternate_titles: 'Joy',
      modes: ['major'],
      status: 'known',
    })
    const { tune: out, userTune: outUser } = inputsFromValues({
      ...values,
      alternate_titles: ' Joy , Soldier ,',
      genre: '  ',
    })
    expect(out.alternate_titles).toEqual(['Joy', 'Soldier'])
    expect(out.genre).toBeNull()
    expect(outUser.notes).toBeNull()
  })

  it('keeps no more alternate titles than a tune holds', () => {
    const count = TUNE_LIMITS.alternate_titles_count
    const names = Array.from({ length: count + 3 }, (_, n) => `Title ${n}`)
    const { tune } = inputsFromValues({ ...emptyValues(), alternate_titles: names.join(', ') })
    expect(tune.alternate_titles).toEqual(names.slice(0, count))
  })

  it('falls back when a stored mode or time signature is unknown', () => {
    const tune = tuneRow('s1', 'Odd', { modes: ['lydian'], time_signature: '7/8' })
    const values = valuesFromRows(tune, userTuneRow('u1', 's1', { status: 'bogus' }))
    expect(values).toMatchObject({ modes: [], time_signature: '', status: 'want_to_learn' })
  })

  it.each([
    ['a save that leaves it', (values: TuneFormValues) => values, '7/8'],
    ['a type pick', (values: TuneFormValues) => typeChanged(values, 'Jig'), '7/8'],
    ['None', (values: TuneFormValues) => timeSignatureChanged(values, ''), null],
    ['a pick', (values: TuneFormValues) => timeSignatureChanged(values, '3/4'), '3/4'],
  ] as const)('saves an unrecognized stored time signature after %s', (_, edit, want) => {
    const tune = tuneRow('t1', 'Odd', { time_signature: '7/8' })
    const { tune: out } = inputsFromValues(edit(valuesFromRows(tune, userTuneRow('u1', 't1'))))
    expect(out.time_signature).toBe(want)
  })

  it('saves an unrecognized stored mode as not set', () => {
    const tune = tuneRow('t1', 'Odd', { modes: ['lydian'] })
    const { tune: out } = inputsFromValues(valuesFromRows(tune, userTuneRow('u1', 't1')))
    expect(out.modes).toEqual([])
  })

  it('saves part modes in order with no gaps', () => {
    const modes: (Mode | '')[] = ['', 'dorian', '']
    const values = { ...emptyValues(), title: 'The Kesh', modes }
    expect(inputsFromValues(values).tune.modes).toEqual(['dorian'])
  })

  it('reads a stored tune into one mode row per part', () => {
    const values = valuesFromRows(
      tuneRow('t1', "Cooley's", { modes: ['major', 'minor'] }),
      userTuneRow('u1', 't1'),
    )
    expect(values.modes).toEqual(['major', 'minor'])
  })

  it('keeps every part mode through a save that never touches them', () => {
    const tune = tuneRow('t1', "Cooley's", { modes: ['major', 'dorian'] })
    const { tune: out } = inputsFromValues(valuesFromRows(tune, userTuneRow('u1', 't1')))
    expect(out.modes).toEqual(['major', 'dorian'])
  })

  it('drops a stored mode this client does not know', () => {
    const values = valuesFromRows(
      tuneRow('t1', "Cooley's", { modes: ['major', 'lydian'] }),
      userTuneRow('u1', 't1'),
    )
    expect(values.modes).toEqual(['major'])
  })

  it('carries the composer through and nulls a blank one', () => {
    const values = valuesFromRows(
      tuneRow('t1', 'Lucy Farr', { composer: 'Ed Reavy' }),
      userTuneRow('u1', 't1'),
    )
    expect(values.composer).toBe('Ed Reavy')
    expect(inputsFromValues({ ...values, composer: '  ' }).tune.composer).toBeNull()
  })

  describe('part mode rows', () => {
    it('shows one empty row for a tune with no mode', () => {
      expect(modeRows([])).toEqual([''])
    })

    it('sets one part and keeps the others', () => {
      expect(partModeChanged(['major', 'minor'], 1, 'dorian')).toEqual(['major', 'dorian'])
    })

    it('sets the first part of a tune with no mode', () => {
      expect(partModeChanged([], 0, 'dorian')).toEqual(['dorian'])
    })

    it('sets the next part after the last one set', () => {
      expect(partModeChanged(['major'], 1, 'dorian')).toEqual(['major', 'dorian'])
    })

    it('empties a part set to a mode this client does not know', () => {
      expect(partModeChanged(['major', 'minor'], 0, 'lydian')).toEqual(['', 'minor'])
    })
  })

  describe('typeChanged', () => {
    it("keeps a tune's stored time signature", () => {
      const next = typeChanged({ ...emptyValues(), time_signature: '4/4' }, 'Jig')
      expect(next).toMatchObject({ tune_type: 'Jig', time_signature: '4/4' })
    })

    it("fills a tune's empty time signature", () => {
      const next = typeChanged({ ...emptyValues(), time_signature: '' }, 'Slide')
      expect(next.time_signature).toBe('12/8')
    })

    it('leaves the time signature for a type without one', () => {
      const next = typeChanged({ ...emptyValues(), time_signature: '' }, 'Air')
      expect(next.time_signature).toBe('')
    })
  })

  it('carries lyrics through and nulls a whitespace-only body', () => {
    const tune = tuneRow('s1', 'Uncle Joe', { lyrics: 'Did you ever go to meeting' })
    const values = valuesFromRows(tune, userTuneRow('u1', 's1'))
    expect(values.lyrics).toBe('Did you ever go to meeting')
    expect(inputsFromValues(values).tune.lyrics).toBe('Did you ever go to meeting')
    expect(inputsFromValues({ ...values, lyrics: '  \n\n  ' }).tune.lyrics).toBeNull()
  })

  it('reads each tuning and capo into the form and writes back a compact map', () => {
    const tunings = {
      hardanger: { tuning: 'x' },
      guitar: { tuning: 'DADGAD', capo: 2 },
      bouzouki: { capo: 3 },
    }
    const tune = tuneRow('s1', 'Sally Ann', { tunings })
    const values = valuesFromRows(tune, userTuneRow('u1', 's1'))
    expect(values.tunings.guitar).toEqual({ tuning: 'DADGAD', capo: '2' })
    expect(values.tunings.bouzouki).toEqual({ tuning: '', capo: '3' })
    expect(values.tunings.violin).toEqual({ tuning: '', capo: '' })
    values.tunings.violin = { tuning: ' Cross A (AEAE) ', capo: '' }
    values.tunings.guitar = { tuning: '', capo: '' }
    expect(inputsFromValues(values, tunings).tune.tunings).toEqual({
      hardanger: { tuning: 'x' },
      bouzouki: { capo: 3 },
      violin: { tuning: 'Cross A (AEAE)' },
    })
  })

  it('keeps an untouched tuning entry exactly as stored', () => {
    const tunings = {
      guitar: { tuning: 'DADGAD', capo: 2, strings: 6 },
      violin: { capo: 1, tuning: 'AEAE' },
    }
    const values = valuesFromRows(tuneRow('s1', 'Sally Ann', { tunings }), userTuneRow('u1', 's1'))
    expect(inputsFromValues(values, tunings).tune.tunings).toEqual(tunings)
  })

  it('keeps the capo when a stored tuning is cleared', () => {
    const tunings = { guitar: { tuning: 'DADGAD', capo: 2 } }
    const values = valuesFromRows(tuneRow('s1', 'Sally Ann', { tunings }), userTuneRow('u1', 's1'))
    values.tunings.guitar = { tuning: '', capo: '2' }
    expect(inputsFromValues(values, tunings).tune.tunings).toEqual({ guitar: { capo: 2 } })
  })

  it('writes only the instruments the form touched for a new tune', () => {
    const values = emptyValues()
    values.tunings.guitar = { tuning: '', capo: '2' }
    expect(inputsFromValues(values).tune.tunings).toEqual({ guitar: { capo: 2 } })
  })

  it('reads a learned-on date into its parts and back, keeping a month past a cleared year', () => {
    expect(learnedOnParts('2019-03-14')).toEqual({ year: '2019', month: '3', day: '14' })
    expect(learnedOnText({ year: '2019', month: '3', day: '' })).toBe('2019-3')
    expect(learnedOnText({ year: '', month: '3', day: '' })).toBe('-3')
    expect(learnedOnParts('-3')).toEqual({ year: '', month: '3', day: '' })
    expect(learnedOnText({ year: '', month: '', day: '' })).toBe('')
  })

  it('stores only a whole learned-on date, never filling a part', () => {
    const learnedOn = (text: string) =>
      inputsFromValues({ ...emptyValues(), title: 'A', learned_on: text }).userTune.learned_on
    expect(learnedOn('2019-3-4')).toBe('2019-03-04')
    expect(learnedOn('2019-03-14')).toBe('2019-03-14')
    expect(learnedOn('2019')).toBeNull()
    expect(learnedOn('2019-3')).toBeNull()
    expect(learnedOn('')).toBeNull()
  })

  it('refuses a learned-on date until it is whole, naming the first part left out', () => {
    expect(learnedOnError('19')).toBe(YEAR_FORMAT)
    expect(learnedOnRefusedPart('19')).toBe('year')
    expect(learnedOnError('-3')).toBe(LEARNED_ON_INCOMPLETE)
    expect(learnedOnRefusedPart('-3')).toBe('year')
    expect(learnedOnError('2019')).toBe(LEARNED_ON_INCOMPLETE)
    expect(learnedOnRefusedPart('2019')).toBe('month')
    expect(learnedOnRefusedPart('2019-3')).toBe('day')
    expect(learnedOnError('2019-3-14')).toBeNull()
    expect(learnedOnError('')).toBeNull()
  })

  it('offers another part mode only once the last is set and while a part is left', () => {
    expect(canAddPartMode([])).toBe(false)
    expect(canAddPartMode(['major'])).toBe(true)
    expect(canAddPartMode(['major', ''])).toBe(false)
    expect(canAddPartMode(['major', 'minor', 'dorian', 'modal'])).toBe(false)
  })
})
