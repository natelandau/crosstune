import { expect, test } from 'vitest'
import { STATUS_LABELS } from '../../../constants'
import { tuneRow, userTuneRow } from '../../../test/rows'
import { learnedFromText } from '../importCopy'
import { catalogDetails } from './tuneDetails'

test.each([
  { names: ['Tom', 'Mary Beth'], shown: [learnedFromText(['Tom', 'Mary Beth'])] },
  { names: [], shown: [] },
])('a catalog tune learned from $names says so after its tunings', ({ names, shown }) => {
  const entry = {
    tune: tuneRow('t0', 'Lost Girl', { key: 'G', tunings: { violin: { tuning: 'AEAE' } } }),
    userTune: userTuneRow('u0', 't0', { status: 'known', learned_from_names: names }),
  }
  const [, , ...afterTuning] = catalogDetails(entry, 0, new Set(['violin'])).split(' · ')
  expect(afterTuning).toEqual([...shown, STATUS_LABELS.known])
})
