import { expect, it } from 'vitest'
import { canTryAIAgain, isReadWithoutAI, type AITextOutcome } from './readWithoutAI'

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

it.each<[string, AITextOutcome, { isNoted: boolean; canTryAgain: boolean }]>([
  ['AI failed or took too long', { kind: 'failed' }, { isNoted: true, canTryAgain: true }],
  ['AI found no tunes', { kind: 'ok', tunes: [] }, { isNoted: true, canTryAgain: false }],
  ['AI is not available', { kind: 'unavailable' }, { isNoted: true, canTryAgain: true }],
  ['the connection was lost', { kind: 'offline' }, { isNoted: true, canTryAgain: true }],
  ['AI gave no usable answer', { kind: 'unusable' }, { isNoted: true, canTryAgain: false }],
  ['the free reads ended', { kind: 'limit', limit: 'free' }, { isNoted: true, canTryAgain: true }],
  ['the day limit came', { kind: 'limit', limit: 'day' }, { isNoted: true, canTryAgain: true }],
  ['the month limit came', { kind: 'limit', limit: 'month' }, { isNoted: true, canTryAgain: true }],
  ['there was no connection', 'offline', { isNoted: true, canTryAgain: true }],
  ['the reads left were not known', 'reads_unknown', { isNoted: true, canTryAgain: true }],
  ['no free read was left', 'no_reads_left', { isNoted: true, canTryAgain: true }],
  ['AI reading was off', 'reading_off', { isNoted: true, canTryAgain: true }],
  ['the text was too long', 'too_long', { isNoted: true, canTryAgain: true }],
  ['AI read it', { kind: 'ok', tunes: [TUNE] }, { isNoted: false, canTryAgain: false }],
  ['the person chose Not Now', 'not_now', { isNoted: false, canTryAgain: false }],
  ['the list needed no AI', 'not_needed', { isNoted: false, canTryAgain: false }],
])('a list for AI when %s', (_, outcome, { isNoted, canTryAgain }) => {
  expect(isReadWithoutAI(outcome, { isTurnedOff: false })).toBe(isNoted)
  // A person who turned AI off knows that it reads nothing.
  expect(isReadWithoutAI(outcome, { isTurnedOff: true })).toBe(false)
  expect(canTryAIAgain(outcome)).toBe(canTryAgain)
})
