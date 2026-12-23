import { getMeta, getPullCursor, setMeta } from './meta'
import type { CrosstuneDb } from './schema'

/** Whether this device's first pull reached its last page. Absent until its first page lands. */
const META_FIRST_PULL_FINISHED = 'first_pull_finished'

/**
 * Whether this device still waits for its first full copy of the account, so an empty catalog
 * here says nothing about the account. Tunes with no pull cursor are a copy waiting for a full
 * refresh, not a first pull.
 */
export function isFirstPullPending(db: CrosstuneDb): Promise<boolean> {
  return db.transaction('r', [db.meta, db.tunes], async () => {
    const finished = await getMeta<boolean | null>(db, META_FIRST_PULL_FINISHED, null)
    if (finished !== null) return !finished
    return (await getPullCursor(db)) === 0 && (await db.tunes.count()) === 0
  })
}

/** Record whether the first pull reached its last page. Call only while it is pending. */
export async function markFirstPull(
  db: CrosstuneDb,
  { finished }: { finished: boolean },
): Promise<void> {
  await setMeta(db, META_FIRST_PULL_FINISHED, finished)
}
