import { expect, it } from 'vitest'
import { tuneRow, userTuneRow } from '../test/rows'
import { bulkPatchFields, titleOnlyFieldsSet, tuneFieldsChanged } from './tuneFields'

const blank = { title: 'Soldier', time_signature: null, composer_names: [] }
const user = { status: 'want_to_learn' as const, learned_from_names: [] }

it('sets only the fields a new tune carries beyond its title', () => {
  expect(titleOnlyFieldsSet(blank, user)).toEqual(['title'])
  expect(
    titleOnlyFieldsSet(
      {
        ...blank,
        key: 'D',
        modes: ['mixolydian'],
        tunings: { violin: { tuning: 'AEAE', capo: 2 } },
        genre: 'Old-time',
        lyrics: 'words',
      },
      { ...user, status: 'learning', notes: 'slow' },
    ),
  ).toEqual(['title', 'status', 'key', 'mode', 'tuning', 'capo', 'genre', 'lyrics', 'notes'])
})

it('leaves out empty values', () => {
  expect(
    titleOnlyFieldsSet(
      { ...blank, key: null, modes: [], composer_names: [], alternate_titles: [], tunings: {} },
      { ...user, learned_from_names: [], notes: null },
    ),
  ).toEqual(['title'])
})

it('counts a time signature as set', () => {
  expect(titleOnlyFieldsSet({ ...blank, time_signature: '4/4' }, user)).toEqual([
    'title',
    'time_signature',
  ])
})

const before = {
  tune: tuneRow('t1', 'Soldier', {
    key: 'D',
    modes: ['mixolydian'],
    composer: 'Trad',
    composer_names: ['Trad'],
  }),
  userTune: userTuneRow('u1', 't1', { status: 'learning', notes: 'old' }),
}

it('reports only changed fields', () => {
  const same = {
    title: 'Soldier',
    key: 'D',
    modes: ['mixolydian' as const],
    composer_names: ['Trad'],
    time_signature: null,
    alternate_titles: [],
    tunings: before.tune.tunings,
    genre: null,
    tune_type: null,
    part_structure: null,
    lyrics: null,
    is_crooked: false,
  }
  expect(tuneFieldsChanged(before, same, { ...user, status: 'learning', notes: 'old' })).toEqual([])
  expect(
    tuneFieldsChanged(before, { ...same, key: 'G' }, { ...user, status: 'known', notes: 'new' }),
  ).toEqual(['status', 'key', 'notes'])
  expect(
    tuneFieldsChanged(
      before,
      { ...same, composer_names: ['Trad', 'Ed Haley'] },
      { ...user, status: 'learning', notes: 'old', learned_from_names: ['Henry Reed'] },
    ),
  ).toEqual(['composer', 'learned_from'])
})

it('maps a bulk patch to the fields it writes', () => {
  expect(bulkPatchFields({ userTune: { status: 'known' } })).toEqual(['status'])
  expect(
    bulkPatchFields({
      tune: { modes: ['dorian'], key: undefined },
      tunings: { violin: 'AEAE' },
    }),
  ).toEqual(['mode', 'tuning'])
})

it.each([
  ['adds a name', { add: ['Ed Haley'], remove: [] }, ['composer', 'learned_from']],
  ['removes a name', { add: [], remove: ['Ed Haley'] }, ['composer', 'learned_from']],
  ['changes nothing', { add: [], remove: [] }, []],
])('reports a bulk name change only when it %s', (_, change, fields) => {
  expect(
    bulkPatchFields({ tune: { composer_names: change }, userTune: { learned_from_names: change } }),
  ).toEqual(fields)
})
