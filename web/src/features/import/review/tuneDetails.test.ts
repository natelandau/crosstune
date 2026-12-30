import { expect, test } from 'vitest'
import { tuneRow, userTuneRow } from '../../../test/rows'
import { learnedFromText } from '../importCopy'
import { catalogDetails } from './tuneDetails'

test.each([{ names: ['Tom', 'Mary Beth'] }, { names: [] }])(
  'the details of a catalog tune say who it was learned from only when that is known: $names',
  ({ names }) => {
    const entry = {
      tune: tuneRow('t0', 'Lost Girl', { key: 'G' }),
      userTune: userTuneRow('u0', 't0', { status: 'known', learned_from_names: names }),
    }
    const details = catalogDetails(entry, 0, new Set(['violin']))
    if (names.length > 0) expect(details).toContain(learnedFromText(names))
    else expect(details).not.toContain(learnedFromText([]))
  },
)
