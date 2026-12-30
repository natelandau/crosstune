import { renderHook } from '@testing-library/react'
import { afterEach, expect, it, vi } from 'vitest'
import { setAIAllowed, settingsId } from '../../../commands/settings'
import { pendingFor } from '../../../db/outbox'
import { openTestDb } from '../../../test/db'
import { dataProviders, fakeEngine, testSession } from '../../../test/providers'
import type { AIQuestion } from './aiAnswers'
import { LONGEST_SYNC_WAIT_MS, useAIPermission, type AIPermission } from './useAIPermission'

afterEach(() => vi.useRealTimers())

const LIST: AIQuestion = { kind: 'text', text: 'Lost Girl' }
const OTHER_LIST: AIQuestion = { kind: 'text', text: 'Sally Ann' }

async function setup(pullLatest: () => Promise<boolean>) {
  const db = openTestDb()
  await setAIAllowed(db, testSession.userId, 'text', true)
  const { result } = renderHook(() => useAIPermission(), {
    wrapper: dataProviders({ db, engine: fakeEngine({ pullLatest }) }),
  })
  return result.current
}

it('a no after a yes that the device held before leaves nothing of it to send', async () => {
  const db = openTestDb()
  const id = settingsId(testSession.userId)
  await setAIAllowed(db, testSession.userId, 'text', true)
  await db.outbox.clear()
  const { result } = renderHook(() => useAIPermission(), {
    wrapper: dataProviders({ db, engine: fakeEngine() }),
  })
  const sent = async () => (await pendingFor(db, 'user_settings', id))?.data?.ai_text_allowed
  await result.current.allow(LIST).saved
  expect(await sent()).toBe(true)
  await result.current.refuse(LIST).saved
  expect(await sent()).toBeUndefined()
})

type Answer = (permission: AIPermission) => Promise<void>
const allow = (question: AIQuestion): Answer => {
  return async (permission) => permission.allow(question).saved
}

it.each<[string, () => Promise<boolean>, Answer, boolean]>([
  ['the sync ended', async () => true, async () => {}, true],
  ['the sync failed', async () => false, async () => {}, false],
  ['the sync hangs', () => new Promise(() => {}), async () => {}, false],
  ['the sync hangs, after a yes here', () => new Promise(() => {}), allow(LIST), true],
  ['the sync failed, after a yes to another list', async () => false, allow(OTHER_LIST), false],
  [
    'the sync failed, after a yes and then a no here',
    async () => false,
    async (permission) => {
      await permission.allow(LIST).saved
      permission.keepYes('text')
      await permission.refuse(LIST).saved
    },
    false,
  ],
  [
    'the sync failed, after a yes in the last import',
    async () => false,
    async (permission) => {
      await permission.allow(LIST).saved
      await permission.startImport()
    },
    false,
  ],
])('a stored yes when %s', async (_, pullLatest, answer, isAllowed) => {
  const permission = await setup(pullLatest)
  await answer(permission)
  // The database of the tests runs on timers that stay real.
  vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
  const allowed = permission.isAllowedNow(LIST)
  await vi.advanceTimersByTimeAsync(LONGEST_SYNC_WAIT_MS)
  expect(await allowed).toBe(isAllowed)
})
