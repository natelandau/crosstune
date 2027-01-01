import Dexie from 'dexie'
import { page } from 'vitest/browser'
import { afterEach, beforeEach, describe, expect, it, onTestFinished, vi } from 'vitest'
import { SignIn } from '../../app/SignIn'
import { clearAccountDeletedHere, markAccountDeletedHere } from '../../auth/session'
import type * as LocalDataModule from '../../db/localData'
import { saveAccountDeletedAt, saveSessionToken } from '../../db/meta'
import { databaseName, openDatabase } from '../../db/schema'
import { interruptedCapture } from '../../test/interruptedCapture'
import { recordingFile, recordingRow, tuneRow } from '../../test/rows'
import { render } from '@testing-library/react'
import { AuthGate } from '../../app/AuthGate'
import { renderWithProviders, stampAxes } from '../../test/render'
import { sessionToken } from '../../test/sessionToken'
import { CANCEL, DELETE } from '../../ui/confirmCopy'
import { countRecordings } from '../../text/format'
import {
  ACCOUNT_DELETED_TITLE,
  DELETE_EVERYTHING_CONFIRM_TITLE,
  DELETE_EVERYTHING_FROM_DEVICE,
  DELETE_FROM_BROWSER,
  DELETE_KEPT_CONFIRM_TITLE,
  DELETED_ACCOUNT_NOTICE,
  KEPT_WORK_NOTICE,
  KEPT_WORK_REVIEW_TITLE,
  REVIEW,
} from './keptDataCopy'

// Other files' databases share this origin, so the sign-in screen sees only this test's.
const scope = vi.hoisted(() => ({ accounts: new Set<string>() }))

vi.mock('../../db/localData', async (importOriginal) => {
  const original = await importOriginal<typeof LocalDataModule>()
  return {
    ...original,
    keptAccountIds: async (signedIn: string | null) =>
      (await original.keptAccountIds(signedIn)).filter((id) => scope.accounts.has(id)),
    listKeptAccountContents: async (signedIn: string | null) =>
      (await original.listKeptAccountContents(signedIn)).filter(({ userId }) =>
        scope.accounts.has(userId),
      ),
  }
})

vi.mock('@clerk/react', () => ({
  SignIn: () => <div>Clerk sign-in form</div>,
  useAuth: () => ({
    isLoaded: true,
    isSignedIn: false,
    userId: null,
    getToken: async () => null,
    signOut: async () => {},
  }),
  useUser: () => ({ isLoaded: true, user: null }),
  useSessionList: () => ({ isLoaded: true, sessions: [] }),
}))

beforeEach(() => {
  scope.accounts.clear()
  vi.spyOn(navigator, 'onLine', 'get').mockReturnValue(true)
})

afterEach(() => {
  clearAccountDeletedHere()
})

/** Answers every account-status request with `status` and, for 200, `deleted`. */
function answerStatus(status: number, deleted = false) {
  return vi
    .spyOn(globalThis, 'fetch')
    .mockImplementation(async () =>
      status === 200
        ? Response.json({ deleted })
        : Response.json(
            { type: 'about:blank', title: 'Error', status, detail: 'refused' },
            { status, headers: { 'Content-Type': 'application/problem+json' } },
          ),
    )
}

/** A signed-out account's database, closed, kept for a recording that never uploaded. */
async function keptAccount({ deleted = false }: { deleted?: boolean } = {}) {
  const userId = `user_${crypto.randomUUID()}`
  scope.accounts.add(userId)
  onTestFinished(() => Dexie.delete(databaseName(userId)))
  const db = openDatabase(userId)
  await saveSessionToken(db, sessionToken(userId))
  await db.tunes.put(tuneRow('t1', 'Reel Practice'))
  await db.recordings.put(recordingRow('r1', { tune_id: 't1', duration_ms: 134_000 }))
  await db.recording_files.put(
    recordingFile('r1', {
      blob: new Blob([new Uint8Array([1, 2, 3])], { type: 'audio/mp4' }),
      local_state: 'blocked_quota',
    }),
  )
  if (deleted) await saveAccountDeletedAt(db, new Date('2026-12-01T00:00:00Z'))
  db.close()
  return userId
}

describe('the sign-in notice for kept accounts', () => {
  it('shows the deleted-account notice once the server says the kept account was deleted', async () => {
    await keptAccount()
    answerStatus(200, true)
    renderWithProviders(<SignIn staleSession={false} />)
    await expect.element(page.getByText(DELETED_ACCOUNT_NOTICE)).toBeVisible()
    await expect.element(page.getByRole('button', { name: REVIEW })).toBeVisible()
    expect(page.getByText(KEPT_WORK_NOTICE).query()).toBeNull()
  })

  it.each([
    ['the server cannot verify the token', true],
    ['offline', false],
  ])('shows the kept-work notice when %s', async (_, online) => {
    vi.spyOn(navigator, 'onLine', 'get').mockReturnValue(online)
    await keptAccount()
    const fetch = answerStatus(401)
    renderWithProviders(<SignIn staleSession={false} />)
    await expect.element(page.getByText(KEPT_WORK_NOTICE)).toBeVisible()
    await expect.element(page.getByRole('button', { name: REVIEW })).toBeVisible()
    // The notice shows from the first listing, before the status check has asked the server.
    await expect.poll(() => fetch.mock.calls.length).toBe(online ? 1 : 0)
    expect(page.getByText(DELETED_ACCOUNT_NOTICE).query()).toBeNull()
  })

  it('shows no notice when nothing is kept', async () => {
    renderWithProviders(<SignIn staleSession={false} />)
    await expect.element(page.getByText('Clerk sign-in form')).toBeVisible()
    expect(page.getByRole('button', { name: REVIEW }).query()).toBeNull()
  })
})

describe('Review', () => {
  it('shows a kept account only as a count', async () => {
    await keptAccount()
    vi.spyOn(navigator, 'onLine', 'get').mockReturnValue(false)
    renderWithProviders(<SignIn staleSession={false} />)
    await page.getByRole('button', { name: REVIEW }).click()
    await expect
      .element(page.getByRole('heading', { name: KEPT_WORK_REVIEW_TITLE, level: 1 }))
      .toBeVisible()
    await expect.element(page.getByText(countRecordings(1), { exact: true })).toBeVisible()
    expect(page.getByText('Reel Practice').query()).toBeNull()
    expect(page.getByRole('button', { name: /^Export/ }).query()).toBeNull()
  })

  it('counts a capture still in progress once', async () => {
    const userId = await keptAccount()
    await interruptedCapture(userId, { lastChunkAt: Date.now() })
    vi.spyOn(navigator, 'onLine', 'get').mockReturnValue(false)
    renderWithProviders(<SignIn staleSession={false} />)
    await page.getByRole('button', { name: REVIEW }).click()
    await expect.element(page.getByText(countRecordings(2), { exact: true })).toBeVisible()
  })

  it.each([
    ['anywhere', false, DELETE_FROM_BROWSER],
    ['in the browser session that found the deletion', true, DELETE_EVERYTHING_FROM_DEVICE],
  ])(
    'opens the account-deleted screen for a deleted account, with titles only %s',
    async (_, foundHere, deleteLabel) => {
      const userId = await keptAccount({ deleted: true })
      if (foundHere) markAccountDeletedHere(userId)
      vi.spyOn(navigator, 'onLine', 'get').mockReturnValue(false)
      renderWithProviders(<SignIn staleSession={false} />)
      await page.getByRole('button', { name: REVIEW }).click()
      await expect.element(page.getByRole('heading', { name: ACCOUNT_DELETED_TITLE })).toBeVisible()
      await expect.element(page.getByRole('button', { name: deleteLabel })).toBeVisible()
      expect(page.getByText('Reel Practice').query() !== null).toBe(foundHere)
    },
  )

  describe.each([
    ['the kept-data review', { deleted: false, foundHere: false }, DELETE_KEPT_CONFIRM_TITLE],
    [
      'the account-deleted screen from Review',
      { deleted: true, foundHere: false },
      DELETE_KEPT_CONFIRM_TITLE,
    ],
    [
      'the account-deleted screen the gate opens',
      { deleted: true, foundHere: true },
      DELETE_EVERYTHING_CONFIRM_TITLE,
    ],
  ])('Delete on %s', (_, { deleted, foundHere }, confirmTitle) => {
    const deleteLabel = foundHere ? DELETE_EVERYTHING_FROM_DEVICE : DELETE_FROM_BROWSER

    /**
     * Opens the screen for one kept account under the sign-in gate, with only the providers the
     * app puts above the gate, and presses its Delete.
     */
    async function pressDelete() {
      const userId = await keptAccount({ deleted })
      if (foundHere) markAccountDeletedHere(userId)
      vi.spyOn(navigator, 'onLine', 'get').mockReturnValue(false)
      stampAxes({ density: 'pointer' })
      render(
        <AuthGate>
          <p>signed in</p>
        </AuthGate>,
      )
      if (!foundHere) await page.getByRole('button', { name: REVIEW }).click()
      await page.getByRole('button', { name: deleteLabel }).click()
      await expect.element(page.getByRole('alertdialog', { name: confirmTitle })).toBeVisible()
      return userId
    }

    it('keeps the database when the question is cancelled', async () => {
      const userId = await pressDelete()
      await page.getByRole('button', { name: CANCEL, exact: true }).click()
      await expect.element(page.getByRole('alertdialog')).not.toBeInTheDocument()
      expect(await Dexie.exists(databaseName(userId))).toBe(true)
      await expect.element(page.getByRole('button', { name: deleteLabel })).toBeVisible()
    })

    it('deletes the database once the person confirms', async () => {
      const userId = await pressDelete()
      await page.getByRole('button', { name: DELETE, exact: true }).click()
      await expect.element(page.getByText('Clerk sign-in form')).toBeVisible()
      // The sign-in form can render before the database delete finishes
      await expect.poll(() => Dexie.exists(databaseName(userId))).toBe(false)
      await expect.element(page.getByRole('button', { name: REVIEW })).not.toBeInTheDocument()
    })
  })
})
