import Dexie from 'dexie'
import { afterEach, beforeEach, describe, expect, it, onTestFinished, vi } from 'vitest'
import { NetworkError } from '../api/client'
import type { Change, ChangeResult, PullRow } from '../api/types'
import {
  setAIAllowed,
  setAllAIAllowed,
  setTunerA4Hz,
  settingsId,
  withdrawAIAnswer,
} from '../commands/settings'
import { pendingFor } from '../db/outbox'
import { CrosstuneDb } from '../db/schema'
import { putRow, recordingTx } from '../commands/write'
import {
  AI_ANSWERS,
  toChangeData,
  type AIPermission,
  type AIReadKind,
  type LocalUserSettings,
} from '../db/types'
import { openTestDb } from '../test/db'
import { createFakeApi, serverRecording } from '../test/fakeApi'
import { recordingRow, userSettingsRow } from '../test/rows'
import { noopAnalytics } from '../usage/client'
import { applyPullPage } from './apply'
import { createSyncEngine } from './engine'

const USER = 'user_1'
const ID = settingsId(USER)

beforeEach(() => {
  vi.useFakeTimers({ toFake: ['Date'] })
  vi.setSystemTime(new Date('2026-09-12T10:00:00.000Z'))
})
afterEach(() => vi.useRealTimers())

type Answers = Partial<Record<AIPermission, boolean>>
const answers = (photos: boolean, text = false): Answers => ({
  ai_photos_allowed: photos,
  ai_text_allowed: text,
})

const pulledSettings = (row: LocalUserSettings): PullRow => ({
  table: 'user_settings',
  row: { ...row, user_id: 'server-user' } as Extract<PullRow, { table: 'user_settings' }>['row'],
})

/**
 * A device, and a server that takes the answers of a push by the rules of the API. Null means that
 * this side has no settings row yet.
 */
function setup({ local, server }: { local: Answers | null; server: Answers | null }) {
  let db = openTestDb()
  const fake = createFakeApi()
  let row = server && userSettingsRow(ID, server)
  const during: (() => Promise<unknown>)[] = []
  let otherTab: Promise<void> | undefined

  const page = (since: number) => ({
    rows: row && row.server_seq > since ? [pulledSettings(row)] : [],
    next_since: Math.max(since, row?.server_seq ?? 0),
    has_more: false,
  })
  /** Fetch a page as another tab does, and return the step that stores it. */
  const fetchInOtherTab = () => {
    const { rows, next_since } = page(0)
    return () => applyPullPage(db, rows, next_since)
  }
  const pullInOtherTab = () => fetchInOtherTab()()
  const nextMoment = () => vi.setSystemTime(Date.now() + 1000)
  const take = (change: Change): ChangeResult => {
    if (!row) {
      row = userSettingsRow(ID, { ...change.data, updated_at: change.updated_at })
      const made = { id: change.id, status: 'applied', saw_latest_row: true }
      return { ...pulledSettings(row), ...made } as ChangeResult
    }
    const stored = row
    const isNewer = change.updated_at > stored.updated_at
    const hasSeenRow = (change.base_server_seq ?? 0) >= stored.server_seq
    const counts = (answer: AIPermission) => {
      const pushed = change.data?.[answer]
      return pushed === false || (pushed === true && isNewer && hasSeenRow)
    }
    const given = Object.fromEntries(
      AI_ANSWERS.map((answer) => [answer, counts(answer) ? change.data?.[answer] : stored[answer]]),
    )
    const isTurnedOff = AI_ANSWERS.some((answer) => stored[answer] && !given[answer])
    row = {
      ...stored,
      ...(isNewer && { ...change.data, updated_at: change.updated_at }),
      ...given,
      server_seq: stored.server_seq + (isNewer || isTurnedOff ? 1 : 0),
    }
    const status = isNewer || change.updated_at === row.updated_at ? 'applied' : 'stale'
    const answered = { id: change.id, status, saw_latest_row: hasSeenRow }
    return { ...pulledSettings(row), ...answered } as ChangeResult
  }
  fake.respondToPush(async (changes) => {
    const results = changes.map(take)
    for (const step of during.splice(0)) await step()
    return results
  })
  const pull = vi.spyOn(fake.api, 'pull')
  pull.mockImplementation(async (since) => page(since))

  const device = {
    pull,
    fake,
    db: () => db,
    start: async () => {
      if (local) await db.user_settings.put(userSettingsRow(ID, local))
    },
    changeTuner: () => {
      nextMoment()
      return setTunerA4Hz(db, USER, 442)
    },
    answer: (allowed: boolean, kind: AIReadKind = 'photos') => {
      nextMoment()
      return setAIAllowed(db, USER, kind, allowed)
    },
    takeBack: () => withdrawAIAnswer(db, USER, 'photos'),
    turnOff: () => {
      nextMoment()
      return setAllAIAllowed(db, USER, false)
    },
    /** Another device, with its clock ahead by `aheadMs`, gives an answer. The server has it at once. */
    answerElsewhere: async (given: Answers, aheadMs = 0) => {
      nextMoment()
      const updated_at = new Date(Date.now() + aheadMs).toISOString()
      const stored = row ?? userSettingsRow(ID, { server_seq: 0 })
      row = { ...stored, ...given, updated_at, server_seq: stored.server_seq + 1 }
    },
    fetchInOtherTab,
    pullInOtherTab,
    /** Another tab pulls as soon as this one has read the changes of its next push. */
    pullInOtherTabDuringRead: async () => {
      const { outbox } = db
      const startPull = <T>(entry: T): T => {
        outbox.hook('reading').unsubscribe(startPull)
        otherTab = Dexie.ignoreTransaction(pullInOtherTab)
        return entry
      }
      outbox.hook('reading', startPull)
    },
    /** Run the step once the server has the next push, before the device has its answer. */
    duringPush: async (step: () => Promise<unknown>) => void during.push(step),
    /** Run the step once the server has the next pull, before the device has its answer. */
    duringPull: async (step: () => Promise<unknown>) => {
      pull.mockImplementationOnce(async (since) => {
        const pulled = page(since)
        await step()
        return pulled
      })
    },
    sync: async () => {
      const engine = createSyncEngine({
        analytics: noopAnalytics,
        db,
        api: fake.api,
        isOnline: () => true,
      })
      onTestFinished(() => engine.stop())
      await engine.sync()
      await otherTab
      engine.stop()
    },
    reload: async () => {
      const { name } = db
      db.close()
      db = new CrosstuneDb(name)
    },
    /** What the server and the device hold. */
    stored: async () => {
      const held = await db.user_settings.get(ID)
      return [row, held].map((one) => answers(!!one?.ai_photos_allowed, !!one?.ai_text_allowed))
    },
  }
  return device
}
type Device = ReturnType<typeof setup>

it.each<{
  name: string
  local: Answers | null
  server: Answers | null
  steps: ((device: Device) => Promise<unknown>)[]
  expected: Answers
}>([
  {
    name: 'another setting brings no old yes back',
    local: answers(true, true),
    server: answers(false, false),
    steps: [(d) => d.changeTuner()],
    expected: answers(false, false),
  },
  {
    name: 'a first settings row takes the answers that the server has',
    local: null,
    server: answers(true, false),
    steps: [(d) => d.changeTuner()],
    expected: answers(true, false),
  },
  {
    name: 'an answer to one question leaves the other one out',
    local: answers(false, true),
    server: answers(false, false),
    steps: [(d) => d.answer(true)],
    expected: answers(true, false),
  },
  {
    name: 'a change of another setting keeps an answer that waits',
    local: answers(false),
    server: answers(false),
    steps: [(d) => d.answer(true), (d) => d.changeTuner()],
    expected: answers(true),
  },
  {
    name: 'a yes counts when this device holds one already',
    local: answers(true),
    server: answers(false),
    steps: [(d) => d.answer(true)],
    expected: answers(true),
  },
  {
    name: 'a no counts when this device holds one already',
    local: answers(false),
    server: answers(true),
    steps: [(d) => d.answer(false)],
    expected: answers(false),
  },
  {
    name: 'the switch counts when it is off on this device already',
    local: answers(false, false),
    server: answers(true, true),
    steps: [(d) => d.turnOff()],
    expected: answers(false, false),
  },
  {
    name: 'a yes that is taken back before a push is not sent',
    local: answers(true),
    server: answers(false),
    steps: [(d) => d.answer(true), (d) => d.takeBack()],
    expected: answers(false),
  },
  {
    name: 'an answer is sent after a reload',
    local: answers(false),
    server: answers(false),
    steps: [(d) => d.answer(true), (d) => d.reload(), (d) => d.changeTuner()],
    expected: answers(true),
  },
  {
    name: 'an answer is sent again after a push with no answer',
    local: answers(false),
    server: answers(false),
    steps: [
      (d) => d.answer(true),
      async ({ fake, sync }) => {
        fake.fail(new NetworkError(new TypeError('Failed to fetch')))
        await sync()
        fake.fail(null)
      },
      (d) => d.changeTuner(),
    ],
    expected: answers(true),
  },
  {
    name: 'a setting changed during a push does not send its answer again',
    local: answers(true),
    server: answers(true),
    steps: [
      (d) => d.answer(false),
      (d) =>
        d.duringPush(async () => {
          await d.answerElsewhere(answers(true))
          await d.changeTuner()
        }),
      (d) => d.sync(),
    ],
    expected: answers(true),
  },
  {
    name: 'an older answer that the server refused is not sent again',
    local: answers(false),
    server: answers(false),
    steps: [
      (d) => d.answer(true),
      (d) => d.answerElsewhere(answers(false)),
      (d) => d.duringPush(() => d.changeTuner()),
      (d) => d.sync(),
    ],
    expected: answers(false),
  },
  {
    name: 'the same answer given again during a push is sent',
    local: answers(true),
    server: answers(true),
    steps: [
      (d) => d.answer(false),
      (d) =>
        d.duringPush(async () => {
          await d.answerElsewhere(answers(true))
          await d.answer(false)
        }),
      (d) => d.sync(),
    ],
    expected: answers(false),
  },
  {
    name: 'a yes to text during the push of a yes to photos leaves both on',
    local: answers(false),
    server: answers(false),
    steps: [
      (d) => d.answer(true),
      (d) => d.duringPush(() => d.answer(true, 'text')),
      (d) => d.sync(),
    ],
    expected: answers(true, true),
  },
  {
    name: 'a yes during the pull after another yes leaves both on',
    local: answers(false),
    server: answers(false),
    steps: [
      (d) => d.answer(true),
      (d) => d.duringPull(() => d.answer(true, 'text')),
      (d) => d.sync(),
    ],
    expected: answers(true, true),
  },
  {
    name: 'a yes during the push of another setting is kept',
    local: answers(false),
    server: answers(false),
    steps: [(d) => d.changeTuner(), (d) => d.duringPush(() => d.answer(true)), (d) => d.sync()],
    expected: answers(true),
  },
  {
    name: 'a no from another device drops a yes given during the push of another setting',
    local: answers(true),
    server: answers(true),
    steps: [
      (d) => d.answerElsewhere(answers(false)),
      (d) => d.changeTuner(),
      (d) => d.duringPush(() => d.answer(true)),
      (d) => d.sync(),
    ],
    expected: answers(false),
  },
  {
    name: 'a second no from another device drops a yes given during the push of another setting',
    local: answers(false),
    server: answers(false),
    steps: [
      (d) => d.answerElsewhere(answers(true)),
      (d) => d.answerElsewhere(answers(false)),
      (d) => d.changeTuner(),
      (d) => d.duringPush(() => d.answer(true)),
      (d) => d.sync(),
    ],
    expected: answers(false),
  },
  {
    name: 'a yes during the push that makes the first settings row is kept',
    local: null,
    server: null,
    steps: [
      (d) => d.changeTuner(),
      (d) => d.changeTuner(),
      (d) => d.duringPush(() => d.answer(true)),
      (d) => d.sync(),
    ],
    expected: answers(true),
  },
  {
    name: 'a no that another tab pulls while a push is read stops a waiting yes',
    local: answers(false),
    server: answers(false),
    steps: [
      (d) => d.answerElsewhere(answers(false)),
      (d) => d.answer(true),
      (d) => d.pullInOtherTabDuringRead(),
    ],
    expected: answers(false),
  },
  {
    name: 'a yes counts after a no from a device with its clock ahead came with a refused push',
    local: answers(false),
    server: answers(false),
    steps: [
      (d) => d.answerElsewhere(answers(false), 3 * 60_000),
      (d) => d.changeTuner(),
      (d) => d.duringPush(() => d.changeTuner()),
      async (d) => {
        d.pull.mockRejectedValueOnce(new NetworkError(new TypeError('Failed to fetch')))
        await d.sync()
      },
      (d) => d.answer(true),
    ],
    expected: answers(true),
  },
  {
    name: 'a yes that the server did not take is off here too',
    local: answers(false),
    server: answers(false),
    steps: [(d) => d.answerElsewhere(answers(false)), (d) => d.answer(true)],
    expected: answers(false),
  },
  {
    name: 'a yes counts after another setting waited while the row of another device came',
    local: answers(true),
    server: answers(true),
    steps: [
      (d) => d.answerElsewhere(answers(false)),
      (d) => d.duringPull(() => d.changeTuner()),
      (d) => d.sync(),
      (d) => d.answer(true),
    ],
    expected: answers(true),
  },
  {
    name: 'a no given while a newer row is pulled turns AI off',
    local: answers(true),
    server: answers(true),
    steps: [
      (d) =>
        d.duringPull(async () => {
          await d.answer(false)
          await d.answerElsewhere(answers(true))
        }),
      (d) => d.sync(),
    ],
    expected: answers(false),
  },
  {
    name: 'an older change of another setting turns no newer yes off',
    local: answers(false),
    server: answers(false),
    steps: [(d) => d.changeTuner(), (d) => d.answerElsewhere(answers(true))],
    expected: answers(true),
  },
  {
    name: 'an older no turns a newer yes off',
    local: answers(true),
    server: answers(true),
    steps: [(d) => d.answer(false), (d) => d.answerElsewhere(answers(true))],
    expected: answers(false),
  },
])('$name', async ({ local, server, steps, expected }) => {
  const device = setup({ local, server })
  await device.start()
  for (const step of steps) await step(device)
  await device.sync()
  expect(await device.stored()).toEqual([expected, expected])
  expect(await pendingFor(device.db(), 'user_settings', ID)).toBeUndefined()
})

describe.each([
  { when: 'older than the waiting change', updated_at: '2026-09-12T09:00:00.000Z' },
  { when: 'newer than the waiting change', updated_at: '2026-09-12T11:00:00.000Z' },
])('a pulled row that is $when', ({ updated_at }) => {
  it.each<{ waits: boolean | null; pulled: boolean; after: boolean; pushed: false | undefined }>([
    { waits: null, pulled: true, after: true, pushed: undefined },
    { waits: null, pulled: false, after: false, pushed: undefined },
    { waits: false, pulled: true, after: false, pushed: false },
    { waits: false, pulled: false, after: false, pushed: false },
    { waits: true, pulled: true, after: true, pushed: undefined },
    { waits: true, pulled: false, after: false, pushed: undefined },
  ])('waits: $waits, pulled: $pulled', async ({ waits, pulled, after, pushed }) => {
    const db = openTestDb()
    await db.user_settings.put(userSettingsRow(ID, answers(!pulled)))
    await setTunerA4Hz(db, USER, 442)
    if (waits !== null) await setAIAllowed(db, USER, 'photos', waits)
    const server = { ...userSettingsRow(ID, answers(pulled)), updated_at, server_seq: 9 }
    const row = { ...server, user_id: 'server-user' }
    await applyPullPage(db, [{ table: 'user_settings', row } as PullRow], 9)
    const held = await db.user_settings.get(ID)
    expect(held).toMatchObject({ ...answers(after), server_seq: 9 })
    const queued = await pendingFor(db, 'user_settings', ID)
    expect(queued?.data?.ai_photos_allowed).toBe(pushed)
  })
})

it.each([
  { name: 'alone', next: async () => {}, tuner_a4_hz: 440 },
  { name: 'with a later change', next: (d: Device) => d.changeTuner(), tuner_a4_hz: 442 },
])('a change that an older version queued is pushed $name', async ({ next, tuner_a4_hz }) => {
  const device = setup({ local: null, server: answers(true) })
  const updated_at = new Date().toISOString()
  const changed = userSettingsRow(ID, { new_tune_genre: 'Old-time', updated_at })
  for (const answer of AI_ANSWERS) delete changed[answer]
  await device.db().user_settings.put(changed)
  await device.db().outbox.add({
    table: 'user_settings',
    row_id: ID,
    op: 'upsert',
    updated_at,
    data: toChangeData(changed, 'user_settings'),
  })
  await next(device)
  await device.sync()
  const pushed = { new_tune_genre: 'Old-time', tuner_a4_hz }
  expect(device.fake.pushes.flat().map(({ data }) => data)).toMatchObject([pushed])
  expect(await device.stored()).toEqual([answers(true), answers(true)])
  expect(await pendingFor(device.db(), 'user_settings', ID)).toBeUndefined()
})

it.each([
  { name: 'nothing changed here', next: async () => {} },
  { name: 'another setting changed here', next: (d: Device) => d.changeTuner() },
])('an older push result keeps a no that another tab pulled, when $name', async ({ next }) => {
  const device = setup({ local: answers(true, true), server: answers(true, true) })
  await device.start()
  await device.answer(false)
  await device.duringPush(async () => {
    await device.answerElsewhere({ ai_text_allowed: false })
    await device.pullInOtherTab()
    await next(device)
  })
  await device.sync()
  // Checked before the next push, whose result would bring the no again.
  expect(await device.stored()).toEqual([answers(false, false), answers(false, false)])
})

it('a page that another tab fetched before a no was pushed does not turn AI on', async () => {
  const device = setup({ local: answers(true), server: answers(true) })
  await device.start()
  const storeOldPage = device.fetchInOtherTab()
  await device.answer(false)
  await device.sync()
  await storeOldPage()
  // Checked before the next pull, which would bring the no again.
  expect(await device.stored()).toEqual([answers(false), answers(false)])
})

it('a row of another table keeps its server_seq while a newer change waits', async () => {
  const db = openTestDb()
  const recording = recordingRow('recording-1', { server_seq: 1 })
  await recordingTx(db, () => putRow(db, 'recordings', recording))
  const updated_at = '2025-12-31T00:00:00.000Z'
  const row = serverRecording({ id: recording.id, updated_at, server_seq: 9 })
  await applyPullPage(db, [{ table: 'recordings', row }], 9)
  expect((await db.recordings.get(recording.id))?.server_seq).toBe(1)
})

it('takes the answers that come back with a refused push while a change waits', async () => {
  const device = setup({ local: answers(true, false), server: answers(true, false) })
  await device.start()
  await device.changeTuner()
  await device.answerElsewhere(answers(false, true))
  await device.duringPush(() => device.changeTuner())
  device.pull.mockRejectedValueOnce(new NetworkError(new TypeError('Failed to fetch')))
  await device.sync()
  expect(await pendingFor(device.db(), 'user_settings', ID)).toBeDefined()
  const [, held] = await device.stored()
  expect(held).toEqual(answers(false, true))
})
