import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import type { UserSettingsRow } from '../api/types'
import { getAITurnedOff } from '../db/meta'
import { pendingBatch, pendingFor } from '../db/outbox'
import type { CrosstuneDb } from '../db/schema'
import { applyPullPage } from '../sync/apply'
import { openTestDb } from '../test/db'
import { PROVIDERS } from '../api/vocabulary'
import {
  isAIAllowed,
  SEARCHABLE_PROVIDERS,
  storedSearchProviders,
  storedTunerA4Hz,
  type LocalUserSettings,
} from '../db/types'
import {
  setAIAllowed,
  setAllAIAllowed,
  setAudioQuality,
  setInstruments,
  setNewTuneGenre,
  setNewTuneStatus,
  setTunerA4Hz,
  settingsId,
  toggleInstrumentSetting,
  toggleSearchProvider,
} from './settings'

let db: CrosstuneDb

beforeEach(() => {
  db = openTestDb()
  vi.useFakeTimers({ toFake: ['Date'] })
  vi.setSystemTime(new Date('2026-09-11T10:00:00.000Z'))
})

afterEach(async () => {
  vi.useRealTimers()
})

/** Store a pulled settings row for user_1, as a newer server might send it. */
async function putStoredRow(fields: Record<string, unknown>): Promise<void> {
  const at = '2026-09-11T09:00:00.000Z'
  await db.user_settings.put({
    id: settingsId('user_1'),
    created_at: at,
    updated_at: at,
    deleted_at: null,
    server_seq: 1,
    instruments: [],
    audio_quality: 'standard',
    play_first: 'recordings',
    search_providers: [],
    new_tune_genre: null,
    new_tune_status: 'want_to_learn',
    tuner_a4_hz: 440,
    ...fields,
  } as never)
}

describe('settingsId', () => {
  it('is stable for one user and distinct across users', () => {
    expect(settingsId('user_1')).toBe(settingsId('user_1'))
    expect(settingsId('user_1')).not.toBe(settingsId('user_2'))
    expect(settingsId('user_1')).toMatch(/^[0-9a-f-]{36}$/)
  })
})

describe('setInstruments', () => {
  it('writes one row and queues it', async () => {
    await setInstruments(db, 'user_1', ['violin', 'five_string_banjo'])
    const rows = await db.user_settings.toArray()
    expect(rows).toHaveLength(1)
    expect(rows[0]).toMatchObject({
      id: settingsId('user_1'),
      instruments: ['violin', 'five_string_banjo'],
      created_at: '2026-09-11T10:00:00.000Z',
      updated_at: '2026-09-11T10:00:00.000Z',
      deleted_at: null,
      server_seq: 0,
    })
    const batch = await pendingBatch(db, 10)
    expect(batch).toHaveLength(1)
    expect(batch[0]).toMatchObject({
      table: 'user_settings',
      row_id: settingsId('user_1'),
      op: 'upsert',
      data: {
        instruments: ['violin', 'five_string_banjo'],
        created_at: '2026-09-11T10:00:00.000Z',
      },
    })
  })

  it('updates the same row on a second call and keeps created_at', async () => {
    await setInstruments(db, 'user_1', ['violin'])
    vi.setSystemTime(new Date('2026-09-11T10:05:00.000Z'))
    await setInstruments(db, 'user_1', ['five_string_banjo'])
    const rows = await db.user_settings.toArray()
    expect(rows).toHaveLength(1)
    expect(rows[0]).toMatchObject({
      instruments: ['five_string_banjo'],
      created_at: '2026-09-11T10:00:00.000Z',
      updated_at: '2026-09-11T10:05:00.000Z',
    })
  })

  it('dedupes a repeated instrument', async () => {
    await setInstruments(db, 'user_1', ['violin', 'violin'])
    const rows = await db.user_settings.toArray()
    expect(rows[0]?.instruments).toEqual(['violin'])
  })
})

describe('toggleInstrumentSetting', () => {
  it('preserves an instrument this client does not recognize', async () => {
    await db.user_settings.put({
      id: settingsId('user_1'),
      created_at: '2026-09-11T09:00:00.000Z',
      updated_at: '2026-09-11T09:00:00.000Z',
      deleted_at: null,
      server_seq: 0,
      instruments: ['violin', 'harmonica'],
      audio_quality: 'standard',
      play_first: 'recordings',
      new_tune_genre: null,
      new_tune_status: 'want_to_learn',
      tuner_a4_hz: 440,
      ai_photos_allowed: false,
      ai_text_allowed: false,
    })
    await toggleInstrumentSetting(db, 'user_1', 'five_string_banjo', true)
    const row = await db.user_settings.get(settingsId('user_1'))
    expect(row?.instruments).toEqual(['violin', 'five_string_banjo', 'harmonica'])
  })

  it('dedupes a repeated unrecognized instrument', async () => {
    await db.user_settings.put({
      id: settingsId('user_1'),
      created_at: '2026-09-11T09:00:00.000Z',
      updated_at: '2026-09-11T09:00:00.000Z',
      deleted_at: null,
      server_seq: 0,
      instruments: ['violin', 'harmonica', 'harmonica'],
      audio_quality: 'standard',
      play_first: 'recordings',
      new_tune_genre: null,
      new_tune_status: 'want_to_learn',
      tuner_a4_hz: 440,
      ai_photos_allowed: false,
      ai_text_allowed: false,
    })
    await toggleInstrumentSetting(db, 'user_1', 'five_string_banjo', true)
    const row = await db.user_settings.get(settingsId('user_1'))
    expect(row?.instruments).toEqual(['violin', 'five_string_banjo', 'harmonica'])
  })

  it('toggles on from no row', async () => {
    await toggleInstrumentSetting(db, 'user_1', 'five_string_banjo', true)
    const row = await db.user_settings.get(settingsId('user_1'))
    expect(row?.instruments).toEqual(['five_string_banjo'])
  })

  it('toggles the only instrument off', async () => {
    await toggleInstrumentSetting(db, 'user_1', 'violin', false)
    const row = await db.user_settings.get(settingsId('user_1'))
    expect(row?.instruments).toEqual([])
  })

  it('applies both toggles when two are issued without awaiting the first', async () => {
    const first = toggleInstrumentSetting(db, 'user_1', 'five_string_banjo', true)
    const second = toggleInstrumentSetting(db, 'user_1', 'violin', false)
    await Promise.all([first, second])
    const row = await db.user_settings.get(settingsId('user_1'))
    expect(row?.instruments).toEqual(['five_string_banjo'])
  })

  it('keeps the audio quality when instruments change and sets it on its own', async () => {
    await setAudioQuality(db, 'user_1', 'high')
    await toggleInstrumentSetting(db, 'user_1', 'five_string_banjo', true)
    const row = await db.user_settings.get(settingsId('user_1'))
    expect(row?.audio_quality).toBe('high')
    expect(row?.instruments).toContain('five_string_banjo')
    expect((await pendingFor(db, 'user_settings', settingsId('user_1')))?.data).toMatchObject({
      audio_quality: 'high',
    })
  })
})

describe('play_first', () => {
  it('keeps a value this client does not know through other settings edits', async () => {
    await putStoredRow({ play_first: 'future_choice' })
    await setInstruments(db, 'user_1', ['violin'])
    expect((await db.user_settings.get(settingsId('user_1')))?.play_first).toBe('future_choice')
    expect((await pendingFor(db, 'user_settings', settingsId('user_1')))?.data).toMatchObject({
      play_first: 'future_choice',
    })
  })
})

describe('setAudioQuality', () => {
  it('keeps a value this client does not know through other settings edits', async () => {
    await putStoredRow({ audio_quality: 'lossless' })
    await setInstruments(db, 'user_1', ['violin'])
    expect((await db.user_settings.get(settingsId('user_1')))?.audio_quality).toBe('lossless')
    expect((await pendingFor(db, 'user_settings', settingsId('user_1')))?.data).toMatchObject({
      audio_quality: 'lossless',
    })
  })
})

describe('writeSettings', () => {
  it('keeps a server field this client does not know and pushes it back', async () => {
    await putStoredRow({ future_field: 'kept' })
    await setInstruments(db, 'user_1', ['violin'])
    const row = (await db.user_settings.get(settingsId('user_1'))) as unknown as Record<
      string,
      unknown
    >
    expect(row.future_field).toBe('kept')
    expect((await pendingFor(db, 'user_settings', settingsId('user_1')))?.data).toMatchObject({
      future_field: 'kept',
    })
  })

  it.each([
    { answers: {} },
    { answers: { ai_photos_allowed: true } },
    { answers: { ai_photos_allowed: false, ai_text_allowed: true } },
  ])('pushes only the AI answers the row holds: $answers', async ({ answers }) => {
    await putStoredRow(answers)
    await setInstruments(db, 'user_1', ['violin'])
    const data = (await pendingFor(db, 'user_settings', settingsId('user_1')))?.data ?? {}
    const pushed = Object.entries(data).filter(([field]) => field.startsWith('ai_'))
    expect(Object.fromEntries(pushed)).toEqual(answers)
  })
})

describe('the AI answers', () => {
  const pushedAnswers = async () => {
    const data = (await pendingFor(db, 'user_settings', settingsId('user_1')))?.data ?? {}
    return Object.fromEntries(Object.entries(data).filter(([field]) => field.startsWith('ai_')))
  }

  it('setAIAllowed writes only the answer that was given', async () => {
    await putStoredRow({ instruments: ['violin'] })
    await setAIAllowed(db, 'user_1', 'photos', true)
    const row = await db.user_settings.get(settingsId('user_1'))
    expect(row?.instruments).toEqual(['violin'])
    expect(isAIAllowed(row, 'photos')).toBe(true)
    expect(isAIAllowed(row, 'text')).toBe(false)
    expect(await pushedAnswers()).toEqual({ ai_photos_allowed: true })
  })

  it('setAIAllowed queues nothing for an answer that is stored', async () => {
    await putStoredRow({ ai_text_allowed: true })
    await setAIAllowed(db, 'user_1', 'text', true)
    expect(await pendingFor(db, 'user_settings', settingsId('user_1'))).toBeUndefined()
  })

  it.each([true, false])('setAllAIAllowed writes both answers: %s', async (allowed) => {
    await putStoredRow({ ai_photos_allowed: true })
    await setAllAIAllowed(db, 'user_1', allowed)
    expect(await pushedAnswers()).toEqual({ ai_photos_allowed: allowed, ai_text_allowed: allowed })
  })

  it('keeps on this device that the person turned AI off, until any yes', async () => {
    const pullAnswer = async (allowed: boolean, updated_at: string) => {
      const row = await db.user_settings.get(settingsId('user_1'))
      const answers = { ai_photos_allowed: false, ai_text_allowed: allowed }
      const pulled = { ...row, ...answers, updated_at, user_id: 'user_1' }
      await applyPullPage(db, [{ table: 'user_settings', row: pulled as UserSettingsRow }], 1)
    }
    const yeses: (() => Promise<void>)[] = [
      () => setAllAIAllowed(db, 'user_1', true),
      () => setAIAllowed(db, 'user_1', 'text', true),
      () => pullAnswer(true, '2026-09-12T10:00:00.000Z'),
    ]
    expect(await getAITurnedOff(db)).toBe(false)
    for (const yes of yeses) {
      await setAllAIAllowed(db, 'user_1', false)
      expect(await getAITurnedOff(db)).toBe(true)
      await yes()
      expect(await getAITurnedOff(db)).toBe(false)
    }
    // A no from another device is not this person's answer here.
    await pullAnswer(false, '2026-09-13T10:00:00.000Z')
    expect(isAIAllowed(await db.user_settings.get(settingsId('user_1')), 'text')).toBe(false)
    expect(await getAITurnedOff(db)).toBe(false)
  })

  it('allows nothing without a row, or with a deleted one', () => {
    expect(isAIAllowed(null, 'photos')).toBe(false)
    const deleted = { ai_photos_allowed: true, deleted_at: '2026-09-11T09:00:00.000Z' }
    expect(isAIAllowed(deleted as LocalUserSettings, 'photos')).toBe(false)
  })
})

describe('the five-string banjo', () => {
  it('is stored and pushed under its own name', async () => {
    await setInstruments(db, 'user_1', ['five_string_banjo'])
    const row = await db.user_settings.get(settingsId('user_1'))
    expect(row?.instruments).toEqual(['five_string_banjo'])
    expect(
      (await pendingFor(db, 'user_settings', settingsId('user_1')))?.data?.instruments,
    ).toEqual(['five_string_banjo'])
  })
})

describe('storedSearchProviders', () => {
  it('falls back to every searchable provider without a row or the field', () => {
    expect(storedSearchProviders(null)).toEqual(SEARCHABLE_PROVIDERS)
    expect(storedSearchProviders(undefined)).toEqual(SEARCHABLE_PROVIDERS)
    expect(storedSearchProviders({} as LocalUserSettings)).toEqual(SEARCHABLE_PROVIDERS)
    expect(SEARCHABLE_PROVIDERS).toHaveLength(8)
    expect(SEARCHABLE_PROVIDERS).not.toContain('other')
  })

  it('lists every provider but other, in the order results group', () => {
    expect(SEARCHABLE_PROVIDERS).toEqual([
      'apple_music',
      'tidal',
      'internet_archive',
      'slippery_hill',
      'youtube',
      'spotify',
      'bandcamp',
      'soundcloud',
    ])
    expect(new Set(SEARCHABLE_PROVIDERS)).toEqual(new Set(PROVIDERS.filter((p) => p !== 'other')))
  })

  it('falls back to every searchable provider for a deleted row', () => {
    const row = {
      deleted_at: '2026-09-11T10:00:00.000Z',
      search_providers: ['tidal'],
    } as unknown as LocalUserSettings
    expect(storedSearchProviders(row)).toEqual(SEARCHABLE_PROVIDERS)
  })

  it('keeps an empty choice empty', () => {
    expect(storedSearchProviders({ search_providers: [] } as unknown as LocalUserSettings)).toEqual(
      [],
    )
  })
})

describe('toggleSearchProvider', () => {
  it('writes the row and queues one entry carrying the field, off then on', async () => {
    await toggleSearchProvider(db, 'user_1', 'tidal', false)
    const off = await db.user_settings.get(settingsId('user_1'))
    expect(off?.search_providers).toEqual(SEARCHABLE_PROVIDERS.filter((p) => p !== 'tidal'))

    await toggleSearchProvider(db, 'user_1', 'tidal', true)
    const on = await db.user_settings.get(settingsId('user_1'))
    expect(on?.search_providers).toEqual(SEARCHABLE_PROVIDERS)

    const batch = await pendingBatch(db, 10)
    expect(batch).toHaveLength(1)
    expect(batch[0]).toMatchObject({
      table: 'user_settings',
      data: { search_providers: SEARCHABLE_PROVIDERS },
    })
  })

  it('keeps values it does not know, after the known ones', async () => {
    const at = '2026-09-11T10:00:00.000Z'
    await db.user_settings.put({
      id: settingsId('user_1'),
      created_at: at,
      updated_at: at,
      deleted_at: null,
      server_seq: 1,
      instruments: [],
      audio_quality: 'standard',
      play_first: 'recordings',
      new_tune_genre: null,
      new_tune_status: 'want_to_learn',
      tuner_a4_hz: 440,
      search_providers: ['tidal', 'future_service'],
    } as never)
    await toggleSearchProvider(db, 'user_1', 'spotify', true)
    const row = await db.user_settings.get(settingsId('user_1'))
    expect(row?.search_providers).toEqual(['tidal', 'spotify', 'future_service'])
    await toggleSearchProvider(db, 'user_1', 'tidal', false)
    expect((await db.user_settings.get(settingsId('user_1')))?.search_providers).toEqual([
      'spotify',
      'future_service',
    ])
  })

  it('never stores other', async () => {
    await toggleSearchProvider(db, 'user_1', 'other', true)
    const row = await db.user_settings.get(settingsId('user_1'))
    expect(row?.search_providers).not.toContain('other')
  })

  it('is kept by setInstruments and setAudioQuality', async () => {
    await toggleSearchProvider(db, 'user_1', 'youtube', false)
    const expected = SEARCHABLE_PROVIDERS.filter((p) => p !== 'youtube')
    await setInstruments(db, 'user_1', ['violin'])
    expect((await db.user_settings.get(settingsId('user_1')))?.search_providers).toEqual(expected)
    await setAudioQuality(db, 'user_1', 'high')
    expect((await db.user_settings.get(settingsId('user_1')))?.search_providers).toEqual(expected)
  })

  it('keeps values it does not know through setInstruments and setAudioQuality', async () => {
    const at = '2026-09-11T10:00:00.000Z'
    const stored = ['tidal', 'future_service']
    await db.user_settings.put({
      id: settingsId('user_1'),
      created_at: at,
      updated_at: at,
      deleted_at: null,
      server_seq: 1,
      instruments: [],
      audio_quality: 'standard',
      play_first: 'recordings',
      new_tune_genre: null,
      new_tune_status: 'want_to_learn',
      tuner_a4_hz: 440,
      search_providers: stored,
    } as never)
    await setInstruments(db, 'user_1', ['violin'])
    expect((await db.user_settings.get(settingsId('user_1')))?.search_providers).toEqual(stored)
    await setAudioQuality(db, 'user_1', 'high')
    expect((await db.user_settings.get(settingsId('user_1')))?.search_providers).toEqual(stored)
    const batch = await pendingBatch(db, 10)
    expect(batch.at(-1)).toMatchObject({ data: { search_providers: stored } })
  })

  it('keeps the choice when instruments toggle', async () => {
    await toggleSearchProvider(db, 'user_1', 'spotify', false)
    await toggleInstrumentSetting(db, 'user_1', 'violin', true)
    expect((await db.user_settings.get(settingsId('user_1')))?.search_providers).not.toContain(
      'spotify',
    )
  })
})

describe('new tune defaults', () => {
  it('start a new settings row with no genre and want to learn', async () => {
    await setInstruments(db, 'user_1', ['violin'])
    expect((await pendingFor(db, 'user_settings', settingsId('user_1')))?.data).toMatchObject({
      new_tune_genre: null,
      new_tune_status: 'want_to_learn',
      tuner_a4_hz: 440,
    })
  })

  it('set a genre and a status and keep the other choices', async () => {
    await setAudioQuality(db, 'user_1', 'high')
    await setNewTuneGenre(db, 'user_1', 'Old-time')
    await setNewTuneStatus(db, 'user_1', 'known')
    const row = await db.user_settings.get(settingsId('user_1'))
    expect(row).toMatchObject({
      audio_quality: 'high',
      new_tune_genre: 'Old-time',
      new_tune_status: 'known',
    })
    expect((await pendingFor(db, 'user_settings', settingsId('user_1')))?.data).toMatchObject({
      new_tune_genre: 'Old-time',
      new_tune_status: 'known',
    })
  })

  it('store a genre as typed, and a blank one as no genre', async () => {
    await setNewTuneGenre(db, 'user_1', 'Cape ')
    expect((await db.user_settings.get(settingsId('user_1')))?.new_tune_genre).toBe('Cape ')
    await setNewTuneGenre(db, 'user_1', '   ')
    expect((await db.user_settings.get(settingsId('user_1')))?.new_tune_genre).toBeNull()
  })

  it('keep a status this client does not know through other settings edits', async () => {
    await putStoredRow({ new_tune_status: 'future_status' })
    await setInstruments(db, 'user_1', ['violin'])
    expect((await pendingFor(db, 'user_settings', settingsId('user_1')))?.data).toMatchObject({
      new_tune_status: 'future_status',
    })
  })
})

describe('setTunerA4Hz', () => {
  it('writes the value and keeps every other field', async () => {
    await putStoredRow({ instruments: ['violin'], audio_quality: 'high', new_tune_genre: 'Reels' })
    await setTunerA4Hz(db, 'user_1', 442)
    expect(await db.user_settings.get(settingsId('user_1'))).toMatchObject({
      instruments: ['violin'],
      audio_quality: 'high',
      new_tune_genre: 'Reels',
      tuner_a4_hz: 442,
    })
    expect((await pendingFor(db, 'user_settings', settingsId('user_1')))?.data).toMatchObject({
      tuner_a4_hz: 442,
    })
  })

  it.each([
    [425, 430],
    [460, 450],
    [441.6, 442],
  ])('holds %s Hz to %s Hz', async (asked, held) => {
    await setTunerA4Hz(db, 'user_1', asked)
    expect((await db.user_settings.get(settingsId('user_1')))?.tuner_a4_hz).toBe(held)
  })

  it('writeSettings keeps tuner_a4_hz when another setting changes', async () => {
    await putStoredRow({ tuner_a4_hz: 442 })
    await setAudioQuality(db, 'user_1', 'high')
    expect(await db.user_settings.get(settingsId('user_1'))).toMatchObject({
      audio_quality: 'high',
      tuner_a4_hz: 442,
    })
    expect((await pendingFor(db, 'user_settings', settingsId('user_1')))?.data).toMatchObject({
      tuner_a4_hz: 442,
    })
  })
})

describe('storedTunerA4Hz', () => {
  it('falls back to 440 for a missing or out-of-range value', () => {
    const row = (hz: unknown) => ({ tuner_a4_hz: hz }) as unknown as LocalUserSettings
    expect(storedTunerA4Hz(undefined)).toBe(440)
    expect(storedTunerA4Hz(null)).toBe(440)
    expect(storedTunerA4Hz(row(undefined))).toBe(440)
    expect(storedTunerA4Hz(row(429))).toBe(440)
    expect(storedTunerA4Hz(row(451))).toBe(440)
    expect(storedTunerA4Hz(row(441.5))).toBe(440)
    expect(storedTunerA4Hz(row(442))).toBe(442)
    expect(storedTunerA4Hz(row(430))).toBe(430)
    expect(storedTunerA4Hz(row(450))).toBe(450)
  })
})
