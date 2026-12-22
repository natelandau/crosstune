import { act, renderHook } from '@testing-library/react'
import Dexie from 'dexie'
import type { ReactNode } from 'react'
import { beforeEach, describe, expect, it, onTestFinished, vi } from 'vitest'
import { setInstruments } from '../../commands/settings'
import { createTune } from '../../commands/tunes'
import { getMeta, META_RECORDINGS_FILTERS, setMeta } from '../../db/meta'
import type { CrosstuneDb } from '../../db/schema'
import { openTestDb } from '../../test/db'
import { dataProviders, fakePlayer } from '../../test/providers'
import { recordingRow } from '../../test/rows'
import { PlayerContext } from '../player/usePlayer'
import { ToastProvider } from '../../ui/Toast'
import { NOT_AUDIO_ERROR } from './addAudioFiles'
import { DELETE } from '../../ui/confirmCopy'
import { useRecordingsScreen } from './useRecordingsScreen'
import { ANY_PICK, DEFAULT_RECORDINGS_FILTERS } from './recordingsFilters'

let db: CrosstuneDb

beforeEach(() => {
  db = openTestDb()
})

function setup() {
  const Data = dataProviders({ db })
  const player = fakePlayer()
  const wrapper = ({ children }: { children: ReactNode }) => (
    <Data>
      <ToastProvider>
        <PlayerContext.Provider value={player}>{children}</PlayerContext.Provider>
      </ToastProvider>
    </Data>
  )
  const confirm = vi.fn().mockResolvedValue(true)
  const view = renderHook(() => useRecordingsScreen({ confirm }), { wrapper })
  return { ...view, confirm }
}

/** Holds the settings row unread until the test ends. */
function holdSettingsRead() {
  let release = () => {}
  const gate = new Dexie.Promise<undefined>((resolve) => (release = () => resolve(undefined)))
  vi.spyOn(db.user_settings, 'get').mockReturnValue(gate as never)
  onTestFinished(release)
}

describe('useRecordingsScreen', () => {
  it('hides Filters while loading', async () => {
    await db.recordings.put(recordingRow('r1'))
    const { result } = setup()
    expect(result.current.ready).toBe(false)
    expect(result.current.showsFilters).toBe(false)
    await expect.poll(() => result.current.showsFilters).toBe(true)
  })

  it('hides Filters with no recordings', async () => {
    const { result } = setup()
    await expect.poll(() => result.current.ready).toBe(true)
    expect(result.current.showsFilters).toBe(false)
  })

  it('keeps Filters while a filter is set and no recording is left', async () => {
    await setMeta(db, META_RECORDINGS_FILTERS, {
      ...DEFAULT_RECORDINGS_FILTERS,
      key: { kind: 'is', value: 'D' },
    })
    const { result } = setup()
    await expect.poll(() => result.current.ready).toBe(true)
    expect(result.current.setCount).toBe(1)
    expect(result.current.showsFilters).toBe(true)
    act(() => result.current.setFilters({ key: ANY_PICK }))
    await expect.poll(() => result.current.showsFilters).toBe(false)
  })

  it('lists only the recordings the filters let through', async () => {
    await db.recordings.bulkPut([
      recordingRow('r1', { player_names: ['Ruth'] }),
      recordingRow('r2', { player_names: ['Ben'] }),
    ])
    const { result } = setup()
    await expect.poll(() => result.current.listed).toBe(2)
    expect(result.current.filterChoices.players).toEqual(['Ben', 'Ruth'])
    act(() => result.current.setFilters({ players: { kind: 'is', value: 'ruth' } }))
    await expect.poll(() => result.current.listed).toBe(1)
    expect(result.current.unfiled.map((view) => view.recording.id)).toEqual(['r1'])
  })

  it('forgets a tuning filter saved for an instrument no longer played', async () => {
    await setInstruments(db, 'user_1', ['violin'])
    await db.recordings.put(recordingRow('r1'))
    await setMeta(db, META_RECORDINGS_FILTERS, {
      ...DEFAULT_RECORDINGS_FILTERS,
      'tuning:guitar': { kind: 'is', value: 'DADGAD' },
    })
    const { result } = setup()
    await expect.poll(() => result.current.ready).toBe(true)
    expect(result.current.listed).toBe(1)
    expect(result.current.setCount).toBe(0)
    act(() => result.current.setFilters({ players: ANY_PICK }))
    await expect
      .poll(async () => (await getMeta(db, META_RECORDINGS_FILTERS, null)) as unknown)
      .toEqual(DEFAULT_RECORDINGS_FILTERS)
  })

  it('keeps a saved tuning filter through a change made before the instruments are read', async () => {
    await setInstruments(db, 'user_1', ['guitar'])
    await setMeta(db, META_RECORDINGS_FILTERS, {
      ...DEFAULT_RECORDINGS_FILTERS,
      players: { kind: 'is', value: 'Ruth' },
      'tuning:guitar': { kind: 'is', value: 'DADGAD' },
    })
    holdSettingsRead()
    const { result } = setup()
    await expect.poll(() => result.current.filters.players.kind).toBe('is')
    act(() => result.current.setFilters({ players: ANY_PICK }))
    await expect
      .poll(async () => (await getMeta(db, META_RECORDINGS_FILTERS, null)) as unknown)
      .toEqual({
        ...DEFAULT_RECORDINGS_FILTERS,
        'tuning:guitar': { kind: 'is', value: 'DADGAD' },
      })
  })

  it('refuses a file that is not audio', async () => {
    const { result } = setup()
    await expect.poll(() => result.current.ready).toBe(true)
    const notes = new File(['notes'], 'notes.txt', { type: 'text/plain' })
    await act(() => result.current.importFiles([notes]))
    await expect.poll(() => result.current.error).toBe(NOT_AUDIO_ERROR)
    expect(await db.recordings.count()).toBe(0)
  })

  it('lists Unfiled apart from the filed recordings, each with Delete as its only action', async () => {
    const { tuneId } = await createTune(
      db,
      { composer_names: [], title: "Soldier's Joy" },
      { learned_from_names: [], status: 'known' },
    )
    await db.recordings.put(recordingRow('r1', { label: 'Loose recording' }))
    await db.recordings.put(recordingRow('r2', { label: 'Filed recording', tune_id: tuneId }))
    const { result } = setup()
    await expect.poll(() => result.current.ready).toBe(true)
    expect(result.current.total).toBe(2)
    expect(result.current.countLabel).toBe('2 recordings')
    expect(result.current.unfiled.map((view) => view.recording.id)).toEqual(['r1'])
    const filed = result.current.filed
    expect(filed.kind === 'flat' ? filed.views.map((view) => view.recording.id) : []).toEqual([
      'r2',
    ])
    const go = (id: string) =>
      [...result.current.unfiled, ...(filed.kind === 'flat' ? filed.views : [])].find(
        (view) => view.recording.id === id,
      )!
    for (const id of ['r1', 'r2']) {
      expect(result.current.actionsFor(go(id)).map((action) => action.label)).toEqual([DELETE])
    }
  })
})
