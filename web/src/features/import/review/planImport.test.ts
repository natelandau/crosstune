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
  ownTitles: [tune.title],
  ...fields,
})

it('writes every value of a new tune', () => {
  const tune = foundTune('Sally Ann', {
    alternateTitles: ['Sally'],
    key: 'A',
    modes: ['major'],
    tunings: { violin: 'AEAE', guitar: 'DADGAD' },
    capos: { guitar: 2, mandolin: 3 },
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
      ownTitles: ['Sally Ann'],
      tune: {
        title: 'Sally Ann',
        alternate_titles: ['Sally'],
        key: 'A',
        modes: ['major'],
        tunings: {
          violin: { tuning: 'AEAE' },
          guitar: { tuning: 'DADGAD', capo: 2 },
          mandolin: { capo: 3 },
        },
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

it('turns on only the instruments whose tunings or capos it saves', () => {
  const mergeInto = {
    tune: tuneRow('t0', 'Lost Girl', { tunings: { violin: { tuning: 'AEAE' } } }),
    userTune: userTuneRow('u0', 't0'),
  }
  const { turnOn } = planImport(
    [
      // The catalog tune has a violin tuning, so the merge saves nothing for the violin.
      row(
        '0',
        foundTune('Lost Girl', {
          tunings: { violin: 'GDGD', mandolin: 'AEAE' },
          capos: { bouzouki: 2 },
        }),
        { mergeInto },
      ),
      row(
        '1',
        foundTune('Shady Grove', {
          tunings: { five_string_banjo: 'gDGCD' },
          capos: { guitar: 1 },
        }),
      ),
    ],
    'known',
  )
  expect(turnOn).toEqual(['five_string_banjo', 'guitar', 'mandolin', 'bouzouki'])
})
