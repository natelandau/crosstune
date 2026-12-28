import { describe, expect, it } from 'vitest'
import type { AIFoundTune } from '../../api/types'
import type { ImportReadFailure, ImportReader } from '../../usage/events'
import { foundTune, type FoundTune } from './foundTune'
import type { SheetStop } from './google/googleSheets'
import { ImportReadError, NoTunesError } from './importReadError'
import {
  failureOfAI,
  failureOfDeviceRead,
  failureOfList,
  failureOfPlaylist,
  failureOfSheet,
  readerOfList,
} from './importReport'
import type { PlaylistRead } from './sources/readPlaylist'
import { ReaderLoadError } from './table/loadReader'

const link = { url: 'https://youtu.be/x', title: null }
const titled = foundTune('Lost Girl')
const bareLink = foundTune('', { links: [link] })

const AI_TUNE: AIFoundTune = {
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

describe('readerOfList', () => {
  it.each<[string, FoundTune[], ImportReader]>([
    ['only links with no title', [bareLink, bareLink], 'links'],
    ['a link beside a title', [bareLink, titled], 'plain'],
    ['a title with a link', [foundTune('Lost Girl', { links: [link] })], 'plain'],
    ['a tune with neither', [foundTune('')], 'plain'],
    ['no tunes', [], 'plain'],
  ])('names what read %s', (_, tunes, reader) => {
    expect(readerOfList(tunes)).toBe(reader)
  })
})

describe('the reason of a read that failed', () => {
  it.each<[string, Parameters<typeof failureOfAI>[0], ImportReadFailure | null]>([
    ['tunes', { kind: 'ok', tunes: [AI_TUNE] }, null],
    ['an answer with no tunes', { kind: 'ok', tunes: [] }, 'unreadable_file'],
    ['a refusal', { kind: 'unusable', isRefused: true }, 'refused'],
    ['an answer that cannot be used', { kind: 'unusable' }, 'other'],
    ['the free limit', { kind: 'limit', limit: 'free' }, 'free_limit'],
    ['the limit of the day', { kind: 'limit', limit: 'day' }, 'daily_limit'],
    ['the limit of the month', { kind: 'limit', limit: 'month' }, 'monthly_limit'],
    ['reading that is off', { kind: 'unavailable' }, 'not_configured'],
    ['no connection', { kind: 'offline' }, 'offline'],
    ['a connection that was lost', { kind: 'failed', cause: 'offline' }, 'offline'],
    ['a time limit', { kind: 'failed', cause: 'timed_out' }, 'timed_out'],
    ['a photo with no bytes', { kind: 'failed', cause: 'unreadable_file' }, 'unreadable_file'],
    ['any other failure', { kind: 'failed' }, 'other'],
    ['no yes', { kind: 'not_allowed' }, null],
    ['Not Now', 'not_now', null],
    ['a list that needs no AI', 'not_needed', null],
    ['a list with no connection', 'offline', 'offline'],
    ['a list that is too long', 'too_long', 'unreadable_file'],
    ['a list with no free read left', 'no_reads_left', 'free_limit'],
    ['a list while reading is off', 'reading_off', 'not_configured'],
    ['a list with the reads not known', 'reads_unknown', 'other'],
  ])('by AI: %s', (_, outcome, reason) => {
    expect(failureOfAI(outcome)).toBe(reason)
  })

  const file = { source: 'file', hasTunes: true, isTurnedOff: false, isKnownAnswer: false } as const
  const empty = { ...file, hasTunes: false }
  const refused = { kind: 'unusable', isRefused: true } as const
  it.each<[string, ...Parameters<typeof failureOfList>, ImportReadFailure | null]>([
    ['that AI refused', refused, file, 'refused'],
    ['that AI refused before', refused, { ...file, isKnownAnswer: true }, null],
    ['with AI turned off', 'offline', { ...file, isTurnedOff: true }, null],
    ['that AI refused, with no tunes', refused, empty, 'refused'],
    ['with no tunes, after Not Now', 'not_now', empty, 'unreadable_file'],
    [
      'with no tunes and AI turned off',
      'offline',
      { ...empty, isTurnedOff: true },
      'unreadable_file',
    ],
    ['with no tunes that was pasted', 'not_now', { ...empty, source: 'paste' }, null],
  ])('of a list %s', (_, outcome, list, reason) => {
    expect(failureOfList(outcome, list)).toBe(reason)
  })

  it.each<[string, Pick<PlaylistRead, 'stop' | 'cause'>, ImportReadFailure | null]>([
    ['a whole read', { stop: null }, null],
    ['a private playlist', { stop: 'not_found' }, 'private_playlist'],
    ['a slow service', { stop: 'too_slow' }, 'timed_out'],
    ['reading that is off', { stop: 'unavailable' }, 'not_configured'],
    ['no connection', { stop: 'offline' }, 'offline'],
    ['a connection that was lost', { stop: 'failed', cause: 'offline' }, 'offline'],
    ['a time limit', { stop: 'failed', cause: 'timed_out' }, 'timed_out'],
    ['any other failure', { stop: 'failed' }, 'other'],
  ])('of a playlist: %s', (_, read, reason) => {
    expect(failureOfPlaylist(read)).toBe(reason)
  })

  it.each<[string, SheetStop, boolean, ImportReadFailure | null]>([
    ['a person who left', { kind: 'cancelled' }, true, null],
    ['a person who left with no connection', { kind: 'cancelled' }, false, null],
    ['access that was refused', { kind: 'refused' }, true, 'refused'],
    ['a sheet that is too large', { kind: 'too_large' }, true, 'unreadable_file'],
    ['a sheet with no tunes', { kind: 'no_tunes' }, true, 'unreadable_file'],
    ['a window that did not open', { kind: 'blocked' }, true, 'other'],
    ['a time limit', { kind: 'unavailable', cause: 'timed_out' }, true, 'timed_out'],
    ['a connection that was lost', { kind: 'unavailable' }, false, 'offline'],
    ['any other failure', { kind: 'unavailable' }, true, 'other'],
  ])('of a Google sheet: %s', (_, stop, isOnline, reason) => {
    expect(failureOfSheet(stop, isOnline)).toBe(reason)
  })

  const shown = (cause: Error) => new Error('For the person', { cause })
  it.each<[string, unknown, boolean, ImportReadFailure]>([
    ['too much text', shown(new ImportReadError('text', 'too_large')), true, 'unreadable_file'],
    ['a file that moved', shown(new DOMException('', 'NotFoundError')), true, 'unreadable_file'],
    ['no tunes', new NoTunesError('For the person'), true, 'unreadable_file'],
    ['a reader that did not load', shown(new ReaderLoadError(null)), true, 'other'],
    ['a reader with no connection', shown(new ReaderLoadError(null)), false, 'offline'],
    ['any other error', new TypeError('x'), true, 'other'],
  ])('on the device: %s', (_, error, isOnline, reason) => {
    expect(failureOfDeviceRead(error, isOnline)).toBe(reason)
  })
})
