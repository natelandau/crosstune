import { expect, it } from 'vitest'
import type { Instrument } from '../../../api/vocabulary'
import { onlyInstrumentText, turnsOnText } from '../importCopy'

const BANJO: Instrument = 'five_string_banjo'

it.each([
  { name: 'none', turnedOn: [], isNamed: false },
  { name: 'one of two', turnedOn: [BANJO], isNamed: true },
])('names in Settings only the instruments that Add turns on: $name', ({ turnedOn, isNamed }) => {
  const text = onlyInstrumentText(['violin', BANJO], turnedOn)
  if (isNamed) expect(text).toContain(turnsOnText([BANJO]))
  else expect(text).not.toContain(turnsOnText([BANJO]))
})
