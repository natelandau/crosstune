import { expect, it } from 'vitest'
import type { Instrument } from '../../../api/vocabulary'
import { onlyInstrumentText, turnsOnText } from '../importCopy'

const BANJO: Instrument = 'five_string_banjo'

it.each([
  { name: 'none', turnedOn: [], says: null },
  { name: 'one of two', turnedOn: [BANJO], says: turnsOnText([BANJO]) },
])('names in Settings only the instruments that Add turns on: $name', ({ turnedOn, says }) => {
  const text = onlyInstrumentText(['violin', BANJO], turnedOn)
  if (says === null) expect(text).not.toContain('Settings')
  else expect(text).toContain(says)
})
