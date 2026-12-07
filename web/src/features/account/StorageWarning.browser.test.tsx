import { afterEach, describe, expect, it, onTestFinished, vi } from 'vitest'
import { page } from 'vitest/browser'
import { act, render } from '@testing-library/react'
import { openTestDb } from '../../test/db'
import { recordingFile, recordingRow } from '../../test/rows'
import { dataProviders } from '../../test/providers'
import { stubPrimaryPointer } from '../../test/tips'
import { addLocalOnlyRows } from '../../db/meta'
import { enqueue } from '../../db/outbox'
import { askToKeepStorage } from '../../platform/storage'
import { STORAGE_WARNING_DESKTOP, STORAGE_WARNING_HOME_SCREEN } from './keptDataCopy'
import { StorageWarning } from './StorageWarning'

afterEach(() => {
  localStorage.clear()
})

function stubOnline(online: boolean): void {
  vi.spyOn(navigator, 'onLine', 'get').mockReturnValue(online)
}

function stubStorage({ kept, refuses = false }: { kept: boolean; refuses?: boolean }) {
  let isKept = kept
  Object.defineProperty(navigator, 'storage', {
    configurable: true,
    value: {
      persisted: async () => isKept,
      persist: async () => (isKept = !refuses),
    },
  })
  onTestFinished(() => void Reflect.deleteProperty(navigator, 'storage'))
}

/** Makes the page run as an installed app, as `(display-mode: standalone)` reports it. */
function stubStandaloneDisplay(): void {
  const original = window.matchMedia
  window.matchMedia = (query: string) =>
    query === '(display-mode: standalone)'
      ? ({ matches: true, media: query } as MediaQueryList)
      : original.call(window, query)
  onTestFinished(() => {
    window.matchMedia = original
  })
}

/** Unsent work for one recording: none, waiting to upload, held by the plan, or refused. */
type Work = 'none' | 'uploadable' | 'planHeld' | 'refused'

async function renderWarning({ work }: { work: Work }) {
  const db = openTestDb()
  if (work !== 'none') {
    await db.recordings.put(recordingRow('r1', { state: 'ready' }))
    await db.recording_files.put(
      recordingFile('r1', {
        local_state: work === 'refused' ? 'failed_upload' : 'captured',
        bytes: 1,
      }),
    )
  }
  if (work === 'planHeld') {
    await enqueue(db, {
      table: 'recordings',
      row_id: 'r1',
      op: 'upsert',
      updated_at: '2026-01-01T00:00:00.000Z',
      data: {},
    })
    await addLocalOnlyRows(db, ['r1'])
  }
  render(<StorageWarning />, { wrapper: dataProviders({ db }) })
}

describe('StorageWarning', () => {
  it.each([
    ['touch', STORAGE_WARNING_HOME_SCREEN],
    ['mouse', STORAGE_WARNING_DESKTOP],
  ] as const)(
    'shows the %s wording when the browser may clear unsent work',
    async (input, text) => {
      stubStorage({ kept: false })
      stubOnline(false)
      stubPrimaryPointer(input)
      await renderWarning({ work: 'uploadable' })
      await expect.element(page.getByText(text, { exact: true })).toBeVisible()
    },
  )

  it('shows the desktop wording on a touch device that runs installed', async () => {
    stubStorage({ kept: false })
    stubOnline(false)
    stubPrimaryPointer('touch')
    stubStandaloneDisplay()
    await renderWarning({ work: 'uploadable' })
    await expect.element(page.getByText(STORAGE_WARNING_DESKTOP, { exact: true })).toBeVisible()
  })

  it.each<[string, Exclude<Work, 'none'>]>([
    ['work that can upload', 'uploadable'],
    ['a recording held by the plan', 'planHeld'],
    ['a recording the server refused', 'refused'],
  ])('shows offline and hides once online with %s', async (_name, work) => {
    stubStorage({ kept: false })
    stubOnline(false)
    stubPrimaryPointer('mouse')
    await renderWarning({ work })
    await expect.element(page.getByText(STORAGE_WARNING_DESKTOP, { exact: true })).toBeVisible()
    stubOnline(true)
    window.dispatchEvent(new Event('online'))
    await expect
      .element(page.getByText(STORAGE_WARNING_DESKTOP, { exact: true }))
      .not.toBeInTheDocument()
  })

  it.each<[string, { kept: boolean; work: Work }]>([
    ['nothing waits', { kept: false, work: 'none' }],
    ['the browser keeps storage', { kept: true, work: 'uploadable' }],
  ])('shows nothing offline when %s', async (_name, { kept, work }) => {
    stubStorage({ kept })
    stubOnline(false)
    stubPrimaryPointer('mouse')
    await renderWarning({ work })
    await vi.waitFor(() => expect(document.body.textContent).not.toContain(STORAGE_WARNING_DESKTOP))
  })

  it('hides once the browser agrees to keep storage', async () => {
    stubStorage({ kept: false })
    stubOnline(false)
    stubPrimaryPointer('mouse')
    await renderWarning({ work: 'uploadable' })
    await expect.element(page.getByText(STORAGE_WARNING_DESKTOP, { exact: true })).toBeVisible()
    await act(async () => {
      await askToKeepStorage()
    })
    await expect
      .element(page.getByText(STORAGE_WARNING_DESKTOP, { exact: true }))
      .not.toBeInTheDocument()
  })
})
