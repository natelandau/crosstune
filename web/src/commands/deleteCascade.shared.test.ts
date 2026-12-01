import { afterEach, vi } from 'vitest'
import type { SyncTableName } from '../db/types'
import { openTestDb } from '../test/db'
import { describeSharedCases, loadSharedCases } from '../test/sharedCases'
import { expectLocalState, seedLocalState, type LocalState } from '../test/syncCases'
import { deleteCascading } from './cascade'
import { deleteTune } from './tunes'
import { recordingTx } from './write'

interface DeleteCascadeInput {
  local: LocalState
  /** `delete_recordings` is the tune delete's opt-in to delete its recordings too. */
  delete: { table: string; id: string; delete_recordings?: boolean }
  at: string
}

const DELETED_TABLES = ['tunes', 'lists', 'recordings'] as const satisfies readonly SyncTableName[]

function isDeletedTable(table: string): table is (typeof DELETED_TABLES)[number] {
  return (DELETED_TABLES as readonly string[]).includes(table)
}

const cases = loadSharedCases<DeleteCascadeInput, { local: LocalState }>(
  import.meta.glob('../../../fixtures/delete-cascade/*.json', { eager: true, import: 'default' }),
  'web',
)

afterEach(() => {
  vi.useRealTimers()
})

describeSharedCases('delete cascade shared cases', cases, 3, async ({ input, expected }) => {
  const { table, id, delete_recordings: deleteRecordings } = input.delete
  if (!isDeletedTable(table)) {
    throw new Error(`delete.table must be one of ${DELETED_TABLES.join(', ')}, got ${table}`)
  }
  const db = openTestDb()
  await seedLocalState(db, input.local)

  if (deleteRecordings !== undefined) {
    if (table !== 'tunes') {
      throw new Error(`delete.delete_recordings applies only to tunes, got table ${table}`)
    }
    // The tune delete command reads its own clock.
    vi.useFakeTimers({ toFake: ['Date'] })
    vi.setSystemTime(new Date(input.at))
    await deleteTune(db, id, { deleteRecordings })
  } else {
    await recordingTx(db, async () => deleteCascading(db, table, id, input.at))
  }

  await expectLocalState(db, expected.local)
})
