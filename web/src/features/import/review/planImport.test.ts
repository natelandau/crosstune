import { expect, it } from 'vitest'
import { tuneRow, userTuneRow } from '../../../test/rows'
import { foundTune, type FoundTune } from '../foundTune'
import { planImport } from './planImport'
import type { RowToWrite } from './reviewModel'

const row = (key: string, tune: FoundTune, fields: Partial<RowToWrite> = {}): RowToWrite => ({
  key,
  tune,
  included: true,
  shortened: false,
  mergeInto: null,
  ...fields,
})

it('writes every value of a new tune', () => {
  const tune = foundTune('Sally Ann', {
    alternateTitles: ['Sally'],
    key: 'A',
    modes: ['major'],
    tunings: { violin: 'AEAE' },
    status: 'known',
    genre: 'Old-time',
    tuneType: 'Reel',
    timeSignature: '4/4',
    partStructure: 'AABB',
    composerNames: ['Ed Haley'],
    learnedFromNames: ['Tom'],
    learnedOn: '2020',
    notes: 'Two parts',
    links: [{ url: 'https://youtu.be/dQw4w9WgXcQ', title: 'At the jam' }],
  })
  expect(planImport([row('0', tune)], 'want_to_learn').tunes).toEqual([
    {
      row: '0',
      kind: 'new',
      tune: {
        title: 'Sally Ann',
        alternate_titles: ['Sally'],
        key: 'A',
        modes: ['major'],
        tunings: { violin: { tuning: 'AEAE' } },
        genre: 'Old-time',
        tune_type: 'Reel',
        time_signature: '4/4',
        part_structure: 'AABB',
        composer_names: ['Ed Haley'],
      },
      userTune: {
        status: 'known',
        learned_from_names: ['Tom'],
        learned_on: '2020',
        notes: 'Two parts',
      },
      links: [
        {
          url: 'https://youtu.be/dQw4w9WgXcQ',
          title: 'At the jam',
          provider: 'youtube',
          provider_ref: 'dQw4w9WgXcQ',
        },
      ],
    },
  ])
})

it('turns on only the instruments whose tunings it saves', () => {
  const mergeInto = {
    tune: tuneRow('t0', 'Lost Girl', { tunings: { violin: { tuning: 'AEAE' } } }),
    userTune: userTuneRow('u0', 't0'),
  }
  const { turnOn } = planImport(
    [
      // The catalog tune has a violin tuning, so the merge saves only the one for mandolin.
      row('0', foundTune('Lost Girl', { tunings: { violin: 'GDGD', mandolin: 'AEAE' } }), {
        mergeInto,
      }),
      row('1', foundTune('Shady Grove', { tunings: { five_string_banjo: 'gDGCD' } })),
    ],
    'known',
  )
  expect(turnOn).toEqual(['five_string_banjo', 'mandolin'])
})
