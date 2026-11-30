import { afterEach, beforeEach, vi } from 'vitest'
import type { CrosstuneDb } from '../db/schema'
import { openTestDb } from '../test/db'
import { describeSharedCases, loadSharedCases } from '../test/sharedCases'
import { expectLocalState, seedLocalState, type LocalState } from '../test/syncCases'
import { deleteList } from './lists'
import { deleteRecording } from './recordings'
import { deleteTune } from './tunes'

interface DeleteCascadeInput {
  local: LocalState
  delete: { table: string; id: string }
  at: string
}

const DELETE_COMMANDS: Record<string, (db: CrosstuneDb, id: string) => Promise<void>> = {
  tunes: deleteTune,
  lists: deleteList,
  recordings: deleteRecording,
}

const cases = loadSharedCases<DeleteCascadeInput, { local: LocalState }>(
  import.meta.glob('../../../fixtures/delete-cascade/*.json', { eager: true, import: 'default' }),
  'web',
)

beforeEach(() => {
  vi.useFakeTimers({ toFake: ['Date'] })
})

afterEach(() => {
  vi.useRealTimers()
})

describeSharedCases('delete cascade shared cases', cases, 3, async ({ input, expected }) => {
  const remove = DELETE_COMMANDS[input.delete.table]
  if (!remove) {
    throw new Error(
      `delete.table must be one of ${Object.keys(DELETE_COMMANDS).join(', ')}, got ${input.delete.table}`,
    )
  }
  const db = openTestDb()
  await seedLocalState(db, input.local)
  vi.setSystemTime(new Date(input.at))

  await remove(db, input.delete.id)

  await expectLocalState(db, expected.local)
})
