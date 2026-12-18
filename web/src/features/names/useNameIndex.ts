import { useLiveQuery } from 'dexie-react-hooks'
import { useDb } from '../../db/DbProvider'
import { nameIndex, type NameUse } from './nameIndex'

const NO_NAMES: NameUse[] = []

/** Every name the user's recordings and tunes hold, kept current as rows change. */
export function useNameIndex(): NameUse[] {
  const db = useDb()
  return (
    useLiveQuery(
      async () =>
        nameIndex({
          recordings: await db.recordings.filter((row) => !row.deleted_at).toArray(),
          tunes: await db.tunes.filter((row) => !row.deleted_at).toArray(),
          userTunes: await db.user_tunes.filter((row) => !row.deleted_at).toArray(),
        }),
      [db],
    ) ?? NO_NAMES
  )
}
