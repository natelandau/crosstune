import { expect } from 'vitest'
import type { ChangeResult, PullRow } from '../api/types'
import { pendingFor } from '../db/outbox'
import type { OutboxEntry } from '../db/types'
import { openTestDb } from '../test/db'
import { describeSharedCases, loadSharedCases } from '../test/sharedCases'
import { expectLocalState, seedLocalState, type LocalState, type SyncPage } from '../test/syncCases'
import { applyPullPage, applyPushResults } from './apply'

interface RevivalPullCase {
  local: LocalState
  pages: SyncPage[]
}

interface RevivalPushCase {
  local: LocalState
  sent: Omit<OutboxEntry, 'seq'>[]
  results: ChangeResult[]
  at: string
}

const revivalFiles = import.meta.glob('../../../fixtures/revival/*.json', {
  eager: true,
  import: 'default',
})
const isPullCase = (path: string) => path.split('/').at(-1)!.startsWith('pull-')

const pullCases = loadSharedCases<RevivalPullCase, { local: LocalState }>(
  Object.fromEntries(Object.entries(revivalFiles).filter(([path]) => isPullCase(path))),
  'web',
)

const pushCases = loadSharedCases<RevivalPushCase, { local: LocalState }>(
  Object.fromEntries(Object.entries(revivalFiles).filter(([path]) => !isPullCase(path))),
  'web',
)

describeSharedCases('revival pull shared cases', pullCases, 2, async ({ input, expected }) => {
  const db = openTestDb()
  await seedLocalState(db, input.local)

  for (const [index, page] of input.pages.entries()) {
    if (index > 0) {
      // Reopen between pages, as after a restart, so a hold kept only in memory fails.
      db.close()
      await db.open()
    }
    await applyPullPage(db, page.rows as PullRow[], page.next_since)
  }

  await expectLocalState(db, expected.local, { listedDataKeys: true })
})

describeSharedCases('revival push shared cases', pushCases, 4, async ({ input, expected }) => {
  const db = openTestDb()
  await seedLocalState(db, input.local)
  // A sent entry carries the seq its row holds in the outbox, as a batch read from the queue
  // does. A sent entry whose row was queued again since keeps that seq.
  const sent: OutboxEntry[] = []
  for (const entry of input.sent) {
    const queued = await pendingFor(db, entry.table, entry.row_id)
    expect(queued, `sent ${entry.table} ${entry.row_id} must be queued`).toBeDefined()
    sent.push({ ...entry, seq: queued!.seq })
  }

  await applyPushResults(db, sent, input.results, { at: input.at })

  await expectLocalState(db, expected.local, { listedDataKeys: true })
})
