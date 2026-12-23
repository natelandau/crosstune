import { getMeta, getPullCursor, setMeta } from './meta'
import { syncTables, type CrosstuneDb } from './schema'

/** Whether this device's first pull reached its last page. Absent until its first page lands. */
const META_FIRST_PULL_FINISHED = 'first_pull_finished'

/**
 * Whether this device still waits for its first full copy of the account, so an empty catalog
 * here says nothing about the account. Rows of any kind with no pull cursor are a copy waiting for
 * a full refresh, not a first pull.
 */
export function isFirstPullPending(db: CrosstuneDb): Promise<boolean> {
  const pulledTables = [...syncTables(db), db.entitlements]
  return db.transaction('r', [db.meta, ...pulledTables], async () => {
    const finished = await getMeta<boolean | null>(db, META_FIRST_PULL_FINISHED, null)
    if (finished !== null) return !finished
    if ((await getPullCursor(db)) !== 0) return false
    const counts = await Promise.all(pulledTables.map((table) => table.count()))
    return counts.every((count) => count === 0)
  })
}

/** Record whether the first pull reached its last page. Call only while it is pending. */
export async function markFirstPull(
  db: CrosstuneDb,
  { finished }: { finished: boolean },
): Promise<void> {
  await setMeta(db, META_FIRST_PULL_FINISHED, finished)
}
