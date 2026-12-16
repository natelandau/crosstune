import { act, renderHook, screen, waitFor } from '@testing-library/react'
import type { Source } from '../../usage/events'
import { recordingAnalytics } from '../../usage/testing'
import type { ReactNode } from 'react'
import { afterEach, beforeEach, describe, expect, it, onTestFinished, vi } from 'vitest'
import { PlayingRecordingsProvider } from '../../billing/PlayingRecordingsProvider'
import { usePlayingRecordings } from '../../billing/usePlayingRecordings'
import * as commands from '../../commands/links'
import { addLink } from '../../commands/links'
import { toggleSearchProvider } from '../../commands/settings'
import { TUNE_NOT_FOUND } from '../../commands/messages'
import { createTune } from '../../commands/tunes'
import { PROVIDER_LABELS } from '../../constants'
import type { CrosstuneDb } from '../../db/schema'
import { openTestDb } from '../../test/db'
import { captureRecording } from '../../test/recordings'
import { dataProviders, fakeEngine, fakePlayer, testSession } from '../../test/providers'
import { ConfirmProvider } from '../../ui/Confirm'
import { ToastProvider } from '../../ui/Toast'
import { PlayerContext } from '../player/usePlayer'
import { SEARCH_NEEDS_CONNECTION, searchService } from '../links/findRecordingsCopy'
import { SEARCHABLE_PROVIDERS } from '../settings/searchProviders'
import { PASTE_LINK } from '../links/pasteLinkCopy'
import { LINK_RECORDING_ITEM } from './linkRecordingCopy'
import { useRecordingsWithFiles } from '../recordings/useRecordings'
import { useTune } from './useTune'
import { useTuneMedia } from './useTuneMedia'
import { PremiumSheetProvider } from '../plan/PremiumSheetProvider'
import { entitlementRow, oldestRecordings } from '../../test/rows'
import { LINK_COPIED, RECORD, SEARCH_ONLINE } from './tuneMediaCopy'
import type { MediaRowActions } from './MediaRow'

vi.mock('../../commands/links', { spy: true })

let db: CrosstuneDb
let ids: { tuneId: string; userTuneId: string }

beforeEach(async () => {
  db = openTestDb()
  ids = await createTune(
    db,
    { composer_names: [], title: "Soldier's Joy", tune_type: 'reel' },
    { learned_from_names: [], status: 'learning' },
  )
})

afterEach(() => {
  vi.restoreAllMocks()
})

function mount({
  start = vi.fn(),
  engine = fakeEngine(),
  analytics = recordingAnalytics(),
}: {
  start?: (options: { tuneId: string; source: Source }) => void
  engine?: ReturnType<typeof fakeEngine>
  analytics?: ReturnType<typeof recordingAnalytics>
} = {}) {
  const Data = dataProviders({ db, engine, analytics })
  const wrapper = ({ children }: { children: ReactNode }) => (
    <Data>
      <ConfirmProvider>
        <ToastProvider>
          <PlayingRecordingsProvider>
            <PremiumSheetProvider>
              <PlayerContext.Provider value={fakePlayer()}>{children}</PlayerContext.Provider>
            </PremiumSheetProvider>
          </PlayingRecordingsProvider>
        </ToastProvider>
      </ConfirmProvider>
    </Data>
  )
  const hook = renderHook(
    ({ id }: { id: string }) => {
      const recordings = useRecordingsWithFiles({ tuneId: id })
      const view = useTune(id)
      const media = useTuneMedia(id, {
        recordings: recordings ?? [],
        links: view?.links ?? [],
        confirm: async () => true,
        startRecording: start,
      })
      const { room } = usePlayingRecordings()
      return { media, room, ready: recordings !== undefined && !!view }
    },
    { wrapper, initialProps: { id: ids.tuneId } },
  )
  return { ...hook, start }
}

const label = (action: { label: string }) => action.label

/** The row's action `id` from its every-action menu. */
const action = (actions: MediaRowActions, id: string) =>
  actions.menu.find((item) => item.id === id)!
const actionIds = (actions: MediaRowActions) => actions.menu.map((item) => item.id)

describe('useTuneMedia', () => {
  it('is empty until the tune has a recording or a link', async () => {
    const { result } = mount()
    await waitFor(() => expect(result.current.ready).toBe(true))
    expect(result.current.media.empty).toBe(true)
    await addLink(db, ids.tuneId, { url: 'https://example.com/a', provider: 'other' })
    await waitFor(() => expect(result.current.media.empty).toBe(false))
    expect(result.current.media.linkRows).toHaveLength(1)
  })

  it('lists a recording row with its pinned state', async () => {
    const id = await captureRecording(db, { tuneId: ids.tuneId })
    const { result } = mount()
    await waitFor(() => expect(result.current.media.recordingRows).toHaveLength(1))
    const [row] = result.current.media.recordingRows
    expect(row!.view.recording.id).toBe(id)
    expect(row!.pinned).toBe(false)
  })

  it('takes a recording out of the tune without deleting it, and reports it as unfiled once', async () => {
    const analytics = recordingAnalytics()
    const id = await captureRecording(db, { tuneId: ids.tuneId })
    const { result } = mount({ analytics })
    await waitFor(() => expect(result.current.media.recordingRows).toHaveLength(1))
    const remove = action(result.current.media.recordingRows[0]!.actions, 'remove')
    act(() => remove.onAction())
    await waitFor(() => expect(result.current.media.recordingRows).toHaveLength(0))
    act(() => remove.onAction())
    await waitFor(() => expect(result.current.media.pending).toBe(false))
    const kept = await db.recordings.get(id)
    expect(kept?.tune_id).toBeNull()
    expect(kept?.deleted_at).toBeFalsy()
    await expect
      .poll(() => analytics.sends())
      .toEqual([{ name: 'recording_unfiled', props: { origin: 'recorded', recording_id: id } }])
  })

  it.each([
    { case: 'is gone', refusal: null, error: TUNE_NOT_FOUND },
    { case: 'cannot be read', refusal: new Error('Read refused'), error: 'Read refused' },
  ])('shows why Remove cannot ask when the tune $case', async ({ refusal, error }) => {
    await captureRecording(db, { tuneId: ids.tuneId })
    const get = vi.spyOn(db.tunes, 'get').mockResolvedValue(undefined)
    const { result } = mount()
    await waitFor(() => expect(result.current.media.recordingRows).toHaveLength(1))
    await waitFor(() => expect(result.current.media.prefill).toBe(''))
    if (refusal) get.mockRejectedValueOnce(refusal)
    act(() => action(result.current.media.recordingRows[0]!.actions, 'remove').onAction())
    await waitFor(() => expect(result.current.media.error).toBe(error))
    expect(result.current.media.recordingRows).toHaveLength(1)
  })

  it('marks the pinned recording row', async () => {
    const id = await captureRecording(db, { tuneId: ids.tuneId })
    await db.user_tunes.update(ids.userTuneId, { play_recording_id: id })
    const { result } = mount()
    await waitFor(() => expect(result.current.media.recordingRows[0]?.pinned).toBe(true))
  })

  it.each([false, true])(
    'offers no pin on a recording the plan does not play (pinned: %s)',
    async (pinned) => {
      await db.entitlements.put(entitlementRow())
      await db.recordings.bulkPut(oldestRecordings())
      const id = await captureRecording(db, { tuneId: ids.tuneId })
      if (pinned) await db.user_tunes.update(ids.userTuneId, { play_recording_id: id })
      const { result } = mount()
      await waitFor(() => expect(result.current.room).toBe(0))
      await waitFor(() => expect(result.current.media.recordingRows[0]?.pinned).toBe(pinned))
      const pinIds = actionIds(result.current.media.recordingRows[0]!.actions).filter((item) =>
        item.includes('play-first'),
      )
      expect(pinIds).toEqual([])
    },
  )

  it('shows a failed upload error on a free plan', async () => {
    const id = await captureRecording(db, { tuneId: ids.tuneId })
    await db.recordings.update(id, { server_seq: 1 })
    await db.recording_files.update(id, { local_state: 'failed_upload', error: 'Refused' })
    await db.entitlements.put(entitlementRow())
    const { result } = mount()
    await waitFor(() => expect(result.current.media.recordingRows[0]?.error).toBe('Refused'))
  })

  it.each([
    { name: 'confirms a copied link', copies: true },
    { name: 'shows no confirmation when the copy fails', copies: false },
  ])('$name', async ({ copies }) => {
    const writeText = vi.fn(async () => {
      if (!copies) throw new Error('Clipboard refused')
    })
    Object.defineProperty(navigator, 'clipboard', { value: { writeText }, configurable: true })
    onTestFinished(() => void delete (navigator as { clipboard?: unknown }).clipboard)
    await addLink(db, ids.tuneId, { url: 'https://example.com/a', provider: 'other' })
    const { result } = mount()
    await waitFor(() => expect(result.current.media.linkRows).toHaveLength(1))
    await act(async () => {
      action(result.current.media.linkRows[0]!.actions, 'copy-link').onAction()
    })
    expect(writeText).toHaveBeenCalledWith('https://example.com/a')
    if (copies) {
      await waitFor(() => expect(screen.getByRole('status')).toHaveTextContent(LINK_COPIED))
    } else {
      await waitFor(() => expect(result.current.media.error).not.toBeNull())
      expect(screen.getByRole('status')).not.toHaveTextContent(LINK_COPIED)
    }
  })

  it('pins a link, and reports it as pinned', async () => {
    const linkId = await addLink(db, ids.tuneId, {
      url: 'https://example.com/a',
      provider: 'other',
    })
    const { result } = mount()
    await waitFor(() => expect(result.current.media.linkRows).toHaveLength(1))
    await act(async () => {
      action(result.current.media.linkRows[0]!.actions, 'play-first-in-lists').onAction()
    })
    await waitFor(() => expect(result.current.media.linkRows[0]!.pinned).toBe(true))
    expect((await db.user_tunes.get(ids.userTuneId))?.play_link_id).toBe(linkId)
  })

  it('offers Add to recordings only for a link whose audio is not yet saved', async () => {
    await addLink(db, ids.tuneId, {
      url: 'https://www.slippery-hill.com/recording/1',
      provider: 'slippery_hill',
      provider_ref: '1',
    })
    await addLink(db, ids.tuneId, { url: 'https://example.com/a', provider: 'other' })
    const { result } = mount()
    await waitFor(() => expect(result.current.media.linkRows).toHaveLength(2))
    const offered = result.current.media.linkRows.map((row) => actionIds(row.actions))
    expect(offered.filter((n) => n.includes('add-to-recordings'))).toHaveLength(1)
  })

  it('names the ways to add: record, link, paste, and find, which needs a connection', async () => {
    const { result, start } = mount()
    await waitFor(() => expect(result.current.ready).toBe(true))
    const { addItems } = result.current.media
    expect(addItems.map(label)).toEqual([RECORD, LINK_RECORDING_ITEM, PASTE_LINK, SEARCH_ONLINE])
    expect(addItems[3]!.refused).toBeUndefined()
    expect(result.current.media.find).toBe(addItems[3])
    act(() => addItems[0]!.onPress())
    expect(start).toHaveBeenCalledWith({ tuneId: ids.tuneId, source: 'tune' })
    act(() => addItems[1]!.onPress())
    expect(result.current.media.linking).toBe(true)
    act(() => addItems[2]!.onPress())
    expect(result.current.media.pasting).toBe(true)
    act(() => result.current.media.setPasting(false))
    act(() => addItems[3]!.onPress())
    expect(result.current.media.finding).toBe(true)
  })

  it('refuses Find while offline', async () => {
    vi.spyOn(navigator, 'onLine', 'get').mockReturnValue(false)
    const { result } = mount()
    await waitFor(() => expect(result.current.ready).toBe(true))
    expect(result.current.media.addItems[3]!.refused).toBe(SEARCH_NEEDS_CONNECTION)
  })

  it('goes straight to the one chosen service, searching from the tune title and type', async () => {
    for (const provider of SEARCHABLE_PROVIDERS.filter((p) => p !== 'youtube')) {
      await toggleSearchProvider(db, testSession.userId, provider, false)
    }
    const searchRecordings = vi.fn(async (_query: string, ..._rest: unknown[]) => ({
      kind: 'failed' as const,
    }))
    const open = vi
      .spyOn(window, 'open')
      .mockReturnValue({ closed: false, location: { href: '' } } as unknown as Window)
    const { result } = mount({ engine: fakeEngine({ searchRecordings }) })
    await waitFor(() => expect(result.current.media.only).toBe('youtube'))
    await waitFor(() =>
      expect(result.current.media.addItems[3]!.label).toBe(searchService(PROVIDER_LABELS.youtube)),
    )
    expect(result.current.media.addItems[3]!.opensTab).toBe(true)
    // The prefill is read ahead of the tap, so the tap waits until it has landed.
    await waitFor(() => expect(result.current.media.prefill).toBe("Soldier's Joy reel"))
    await act(async () => result.current.media.addItems[3]!.onPress())
    await waitFor(() => expect(searchRecordings).toHaveBeenCalledTimes(1))
    expect(open).toHaveBeenCalledTimes(1)
    expect(searchRecordings.mock.calls[0]![0]).toBe("Soldier's Joy reel")
  })

  it('offers no pin once the tune row is gone', async () => {
    await addLink(db, ids.tuneId, { url: 'https://example.com/a', provider: 'other' })
    const { result } = mount()
    await waitFor(() => expect(result.current.media.linkRows).toHaveLength(1))
    await db.user_tunes.update(ids.userTuneId, { deleted_at: '2026-01-02T00:00:00.000Z' })
    await waitFor(() => expect(result.current.media.userTune).toBeUndefined())
    for (const row of result.current.media.linkRows) {
      expect(actionIds(row.actions)).not.toContain('play-first')
      expect(actionIds(row.actions)).not.toContain('play-first-in-lists')
    }
  })

  it('closes every sheet and clears the error line when another tune opens', async () => {
    const other = await createTune(
      db,
      { composer_names: [], title: 'Angeline' },
      { learned_from_names: [], status: 'known' },
    )
    await addLink(db, ids.tuneId, { url: 'https://example.com/a', provider: 'other' })
    vi.spyOn(commands, 'removeLink').mockRejectedValueOnce(new Error('Remove refused'))
    const { result, rerender } = mount()
    await waitFor(() => expect(result.current.media.linkRows).toHaveLength(1))
    await act(async () => {
      action(result.current.media.linkRows[0]!.actions, 'remove').onAction()
    })
    await waitFor(() => expect(result.current.media.error).toBe('Remove refused'))
    act(() => result.current.media.setPasting(true))
    act(() => result.current.media.setFinding(true))
    expect(result.current.media.pasting).toBe(true)
    rerender({ id: other.tuneId })
    expect(result.current.media.error).toBeNull()
    expect(result.current.media.pasting).toBe(false)
    expect(result.current.media.finding).toBe(false)
  })

  it('shows no refusal from the old tune once another tune is open', async () => {
    const other = await createTune(
      db,
      { composer_names: [], title: 'Angeline' },
      { learned_from_names: [], status: 'known' },
    )
    await addLink(db, ids.tuneId, { url: 'https://example.com/a', provider: 'other' })
    let refuse: () => void = () => {}
    const removal = vi.spyOn(commands, 'removeLink').mockImplementationOnce(
      () =>
        new Promise<void>((_, reject) => {
          refuse = () => reject(new Error('Remove refused'))
        }),
    )
    const { result, rerender } = mount()
    await waitFor(() => expect(result.current.media.linkRows).toHaveLength(1))
    act(() => {
      action(result.current.media.linkRows[0]!.actions, 'remove').onAction()
    })
    await waitFor(() => expect(removal).toHaveBeenCalledTimes(1))
    rerender({ id: other.tuneId })
    await waitFor(() => expect(result.current.media.linkRows).toHaveLength(0))
    expect(result.current.media.pending).toBe(true)
    act(() => refuse())
    // Pending falling means the old action has settled, so a late error would be showing.
    await waitFor(() => expect(result.current.media.pending).toBe(false))
    expect(result.current.media.error).toBeNull()
  })

  it('sends archive_recording_saved once a link is saved as a recording', async () => {
    const analytics = recordingAnalytics()
    await addLink(db, ids.tuneId, {
      url: 'https://www.slippery-hill.com/recording/1',
      provider: 'slippery_hill',
      provider_ref: '1',
    })
    const { result } = mount({ analytics })
    await waitFor(() => expect(result.current.media.linkRows).toHaveLength(1))

    act(() => {
      action(result.current.media.linkRows[0]!.actions, 'add-to-recordings').onAction()
    })

    await expect.poll(async () => (await db.recordings.toArray()).length).toBe(1)
    const [saved] = await db.recordings.toArray()
    await expect
      .poll(() => analytics.sends())
      .toEqual([
        {
          name: 'archive_recording_saved',
          props: { source_archive: 'slippery_hill', recording_id: saved!.id, tune_id: ids.tuneId },
        },
      ])
  })

  it.each([
    { held: 5, room: 0, saved: 0, sent: ['premium_offer_shown'] },
    { held: 3, room: 2, saved: 1, sent: ['archive_recording_saved'] },
    { held: 4, room: 1, saved: 1, sent: ['archive_recording_saved', 'recording_limit_reached'] },
  ])(
    'saves a link to recordings only with room left on a free plan ($room left)',
    async ({ held, room, saved, sent }) => {
      const analytics = recordingAnalytics()
      await db.entitlements.put(entitlementRow())
      await db.recordings.bulkPut(oldestRecordings(held))
      await addLink(db, ids.tuneId, {
        url: 'https://www.slippery-hill.com/recording/1',
        provider: 'slippery_hill',
        provider_ref: '1',
      })
      const { result } = mount({ analytics })
      await waitFor(() => expect(result.current.media.linkRows).toHaveLength(1))
      await waitFor(() => expect(result.current.room).toBe(room))

      act(() => {
        action(result.current.media.linkRows[0]!.actions, 'add-to-recordings').onAction()
      })

      await expect.poll(() => analytics.sends().map((send) => send.name)).toEqual(sent)
      expect(await db.recordings.count()).toBe(held + saved)
    },
  )

  it('sends link_removed with the link and its service once the link is removed', async () => {
    const analytics = recordingAnalytics()
    const linkId = await addLink(db, ids.tuneId, {
      url: 'https://open.spotify.com/track/abc',
      provider: 'spotify',
    })
    const { result } = mount({ analytics })
    await waitFor(() => expect(result.current.media.linkRows).toHaveLength(1))

    act(() => {
      action(result.current.media.linkRows[0]!.actions, 'remove').onAction()
    })

    await expect
      .poll(() => analytics.sends())
      .toEqual([{ name: 'link_removed', props: { service: 'spotify', link_id: linkId } }])
  })

  it('sends no link_removed when the removal fails', async () => {
    const analytics = recordingAnalytics()
    await addLink(db, ids.tuneId, { url: 'https://example.com/a', provider: 'other' })
    vi.spyOn(commands, 'removeLink').mockRejectedValueOnce(new Error('no'))
    const { result } = mount({ analytics })
    await waitFor(() => expect(result.current.media.linkRows).toHaveLength(1))

    act(() => {
      action(result.current.media.linkRows[0]!.actions, 'remove').onAction()
    })

    await expect.poll(() => result.current.media.error).not.toBeNull()
    expect(analytics.sends()).toEqual([])
  })

  it('sends find_recordings_used without a count when the one chosen service opens its own site', async () => {
    const analytics = recordingAnalytics()
    for (const provider of SEARCHABLE_PROVIDERS) {
      if (provider !== 'spotify')
        await toggleSearchProvider(db, testSession.userId, provider, false)
    }
    const tab = {
      opener: {} as unknown,
      document: document.implementation.createHTMLDocument(),
      close: vi.fn(),
      closed: false,
    }
    vi.spyOn(window, 'open').mockReturnValue(tab as unknown as Window)
    const engine = fakeEngine({
      searchRecordings: async () => ({
        kind: 'ok',
        groups: [
          {
            provider: 'spotify',
            status: 'search_only',
            results: [],
            search_url: 'https://open.spotify.com/search/silver',
          },
        ],
      }),
    })
    const { result } = mount({ analytics, engine })
    await waitFor(() => expect(result.current.media.only).toBe('spotify'))
    await waitFor(() => expect(result.current.media.prefill).toBeTruthy())

    act(() => result.current.media.addItems[3]!.onPress())

    await expect
      .poll(() => analytics.sends())
      .toEqual([{ name: 'find_recordings_used', props: { service: 'spotify' } }])
  })
})
