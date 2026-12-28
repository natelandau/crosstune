import { expect, it } from 'vitest'
import { isReadWithoutAI, type AITextOutcome } from './readWithoutAI'

const TUNE = {
  title: 'Lost Girl',
  key: null,
  modes: [],
  tuning: null,
  status: null,
  genre: null,
  tune_type: null,
  learned_from_names: [],
  performer: null,
  url: null,
  hard_to_read: false,
  position: null,
  not_imported: [],
}

it.each<[string, AITextOutcome, boolean]>([
  ['AI failed or took too long', { kind: 'failed' }, true],
  ['AI found no tunes', { kind: 'ok', tunes: [] }, true],
  ['AI is not available', { kind: 'unavailable' }, true],
  ['the connection was lost', { kind: 'offline' }, true],
  ['the free reads ended', { kind: 'limit', limit: 'free' }, true],
  ['a Premium limit was reached', { kind: 'limit', limit: 'day' }, true],
  ['there was no connection', 'offline', true],
  ['the reads left were not known', 'reads_unknown', true],
  ['no free read was left', 'no_reads_left', true],
  ['the text was too long', 'too_long', true],
  ['AI read it', { kind: 'ok', tunes: [TUNE] }, false],
  ['the person chose Not Now', 'not_now', false],
  ['the list needed no AI', 'not_needed', false],
])('a list was read without AI when %s', (_, outcome, expected) => {
  expect(isReadWithoutAI(outcome, { isTurnedOff: false })).toBe(expected)
  // A person who turned AI off knows that it reads nothing.
  expect(isReadWithoutAI(outcome, { isTurnedOff: true })).toBe(false)
})
