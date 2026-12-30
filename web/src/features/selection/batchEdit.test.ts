import { describe, expect, it } from 'vitest'
import type { Instrument } from '../../api/vocabulary'
import { tuneRow, userTuneRow } from '../../test/rows'
import { DETAIL_LABELS } from '../tune/detailFields'
import {
  commonNames,
  hasNamesLeft,
  EDIT_FIELD_LABELS,
  isUnchanged,
  namesRoom,
  summarize,
  toPatch,
  visibleEditFields,
  type Touched,
} from './batchEdit'

const a = {
  tune: tuneRow('s1', 'Say Old Man', {
    key: 'A',
    tunings: { violin: { tuning: 'Standard (GDAE)' } },
    is_crooked: false,
  }),
  userTune: userTuneRow('u1', 's1', { status: 'known' }),
}
const b = {
  tune: tuneRow('s2', 'Lost Indian', {
    key: 'A',
    tunings: { violin: { tuning: 'Cross A (AEAE)' } },
    is_crooked: false,
  }),
  userTune: userTuneRow('u2', 's2', { status: 'learning' }),
}

describe('summarize', () => {
  it('reports shared, mixed, and empty fields', () => {
    const summary = summarize([a, b])
    expect(summary.key).toEqual({ kind: 'shared', value: 'A' })
    expect(summary['tuning:violin']).toEqual({ kind: 'mixed' })
    expect(summary.genre).toEqual({ kind: 'empty' })
    expect(summary.status).toEqual({ kind: 'mixed' })
    expect(summary.is_crooked).toEqual({ kind: 'shared', value: false })
  })

  it.each([
    ['no tune has a name', [[], []], undefined, false],
    ['the tunes have different names', [['A'], ['B']], undefined, true],
    ['one tune has a name and one has none', [['A'], []], undefined, true],
    [
      'a shared name is removed and others are left',
      [
        ['A', 'B'],
        ['A', 'C'],
      ],
      { names: [], base: ['A'] },
      true,
    ],
    ['the only name of every tune is removed', [['A'], ['A']], { names: [], base: ['A'] }, false],
  ])('knows whether a name is left when %s', (_, lists, edit, left) => {
    const entries = lists.map((composer_names) => ({
      ...a,
      tune: { ...a.tune, composer_names },
    }))
    expect(hasNamesLeft(entries, 'composer', edit)).toBe(left)
  })

  it('reads the names every tune has', () => {
    const named = (base: typeof a, names: string[]) => ({
      tune: { ...base.tune, composer_names: names },
      userTune: { ...base.userTune, learned_from_names: names },
    })
    const summary = summarize([named(a, ['A', 'B']), named(b, ['A', 'C'])])
    expect(summary.composer).toEqual({ kind: 'names', names: ['A'] })
    expect(summary.learned_from).toEqual({ kind: 'names', names: ['A'] })
  })

  it('treats a mode this client does not know as no value', () => {
    const lydian1 = { ...a, tune: { ...a.tune, modes: ['lydian'] } }
    const lydian2 = { ...b, tune: { ...b.tune, modes: ['lydian'] } }
    expect(summarize([lydian1, lydian2]).mode).toEqual({ kind: 'empty' })

    const major = { ...b, tune: { ...b.tune, modes: ['major'] } }
    expect(summarize([lydian1, major]).mode).toEqual({ kind: 'mixed' })
  })

  it('summarizes part modes as one shared value when every tune agrees', () => {
    const kesh1 = { ...a, tune: { ...a.tune, modes: ['major', 'minor'] } }
    const kesh2 = { ...b, tune: { ...b.tune, modes: ['major', 'minor'] } }
    expect(summarize([kesh1, kesh2]).mode).toEqual({ kind: 'shared', value: 'major, minor' })
  })

  it('treats an unknown status as no value', () => {
    const unknown = { ...a, userTune: { ...a.userTune, status: 'retired' } }
    expect(summarize([unknown]).status).toEqual({ kind: 'empty' })
  })

  it('treats a time signature this client does not know as no value', () => {
    const unknown = { ...a, tune: { ...a.tune, time_signature: '7/8' } }
    expect(summarize([unknown]).time_signature).toEqual({ kind: 'empty' })
    const known = { ...a, tune: { ...a.tune, time_signature: '3/2' } }
    expect(summarize([known]).time_signature).toEqual({ kind: 'shared', value: '3/2' })
  })
})

describe('EDIT_FIELD_LABELS', () => {
  it('labels part structure as the tune form does', () => {
    expect(EDIT_FIELD_LABELS.part_structure).toBe(DETAIL_LABELS.part_structure)
  })
})

describe('visibleEditFields', () => {
  const violin = new Set<Instrument>(['violin'])

  it('shows a tuning for a played instrument or one a selected tune holds', () => {
    const plain = { ...a, tune: { ...a.tune, tunings: {} } }
    const bouzouki = { ...b, tune: { ...b.tune, tunings: { bouzouki: { tuning: 'GDAD' } } } }
    const fields = visibleEditFields([plain, bouzouki], violin)
    expect(fields).toContain('tuning:violin')
    expect(fields).toContain('tuning:bouzouki')
    expect(fields).not.toContain('tuning:guitar')
  })

  it('does not show a tuning field for a capo alone', () => {
    const capo = { ...b, tune: { ...b.tune, tunings: { guitar: { capo: 2 } } } }
    expect(visibleEditFields([a, capo], violin)).not.toContain('tuning:guitar')
  })
})

describe('commonNames', () => {
  it.each([
    [
      'names every list has, in the first list order',
      [
        ['B', 'A', 'C'],
        ['A', 'B'],
      ],
      ['B', 'A'],
    ],
    ['a name spelled another way', [['Ed Haley'], ['ed haley']], ['Ed Haley']],
    ['nothing when one list is empty', [['A'], []], []],
    ['nothing for no lists', [], []],
  ])('keeps %s', (_, lists, names) => {
    expect(commonNames(lists)).toEqual(names)
  })
})

describe('touched fields', () => {
  it.each([
    [['A', 'B'], ['B', 'A'], true],
    [['A'], ['a'], false],
    [['A'], [], false],
    [['A'], ['A', 'D'], false],
  ])('treats names %j over %j as unchanged: %s', (names, edited, unchanged) => {
    expect(isUnchanged({ kind: 'names', names }, { names: edited, base: names })).toBe(unchanged)
  })

  it('treats a value equal to the shared one, or a blank over empty, as unchanged', () => {
    expect(isUnchanged({ kind: 'shared', value: 'A' }, 'A')).toBe(true)
    expect(isUnchanged({ kind: 'shared', value: 'A' }, ' A ')).toBe(false)
    expect(isUnchanged({ kind: 'shared', value: 'A' }, 'D')).toBe(false)
    expect(isUnchanged({ kind: 'empty' }, '')).toBe(true)
    expect(isUnchanged({ kind: 'mixed' }, '')).toBe(false)
  })
})

describe('toPatch', () => {
  const patch = (touched: Touched) => toPatch(touched)

  it('splits touched fields between tune and user tune, trimming and clearing', () => {
    expect(
      patch({
        'tuning:violin': ' Cross A (AEAE) ',
        genre: '',
        mode: null,
        is_crooked: true,
        status: 'known',
      }),
    ).toEqual({
      tune: { genre: null, modes: [], is_crooked: true },
      userTune: { status: 'known' },
      tunings: { violin: 'Cross A (AEAE)' },
    })
  })

  it.each([
    {
      edit: 'names added and removed',
      composer: { names: ['D'], base: ['A'] },
      composerChange: { add: ['D'], remove: ['A'] },
    },
    {
      edit: 'a name respelled in another case',
      composer: { names: ['Tommy Jarrell'], base: ['tommy jarrell'] },
      composerChange: { add: ['Tommy Jarrell'], remove: ['tommy jarrell'] },
    },
  ])(
    'turns $edit into the names added and removed against the names they started from',
    ({ composer, composerChange }) => {
      expect(patch({ composer, learned_from: { names: [], base: ['A'] } })).toEqual({
        tune: { composer_names: composerChange },
        userTune: { learned_from_names: { add: [], remove: ['A'] } },
      })
    },
  )

  it('clears a tuning left blank', () => {
    expect(patch({ 'tuning:guitar': '  ' })).toEqual({
      tune: {},
      userTune: {},
      tunings: { guitar: null },
    })
  })

  it('writes a picked mode as the whole list', () => {
    expect(patch({ mode: 'dorian' }).tune).toEqual({ modes: ['dorian'] })
    expect(patch({ mode: null }).tune).toEqual({ modes: [] })
  })

  it('edits the type', () => {
    expect(patch({ tune_type: 'Reel' }).tune).toEqual({ tune_type: 'Reel' })
  })

  it('skips a value outside its field vocabulary', () => {
    expect(
      patch({ status: 'mastered', mode: 'lydian', time_signature: '13/8', is_crooked: null }),
    ).toEqual({ tune: {}, userTune: {} })
    expect(patch({ time_signature: null }).tune).toEqual({ time_signature: null })
  })

  it('never clears status', () => {
    expect(patch({ status: null })).toEqual({ tune: {}, userTune: {} })
  })
})

describe('namesRoom', () => {
  const many = (count: number) => Array.from({ length: count }, (_, i) => `Composer ${i}`)
  const entry = (id: string, composer_names: string[]) => ({
    tune: tuneRow(id, id, { composer_names }),
    userTune: userTuneRow(`u-${id}`, id),
  })

  it('counts the names the fullest selected tune can still take with the edit applied', () => {
    const entries = [entry('t1', ['Shared', ...many(46)]), entry('t2', ['Shared'])]
    expect(namesRoom(entries, 'composer', undefined)).toBe(3)
    expect(namesRoom(entries, 'composer', { names: ['Shared', 'New'], base: ['Shared'] })).toBe(2)
    expect(namesRoom(entries, 'composer', { names: [], base: ['Shared'] })).toBe(4)
  })
})
