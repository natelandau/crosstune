import type { Table } from 'dexie'
import { RECORDING_LIMITS, TUNE_LIMITS } from '../api/vocabulary'
import type { CrosstuneDb } from '../db/schema'
import { sameList } from '../text/lists'
import { sameText } from '../text/fold'
import { nameListText, replaceName, tidyNames } from '../text/names'
import { now, putRow, writeTx } from './write'

/**
 * The tightest of the API's limits on any list of names, in code points a name and names a list.
 * Every name editor holds a list within it, since the API refuses a row that breaks it.
 */
export const NAME_LIMITS = {
  name: Math.min(
    RECORDING_LIMITS.player_names,
    TUNE_LIMITS.composer_names,
    TUNE_LIMITS.learned_from_names,
  ),
  count: Math.min(
    RECORDING_LIMITS.player_names_count,
    TUNE_LIMITS.composer_names_count,
    TUNE_LIMITS.learned_from_names_count,
  ),
} as const

/** Whether a name is within the API's limit on one name, which counts code points. */
export const nameFits = (name: string) => [...name].length <= NAME_LIMITS.name

/**
 * Each name list column, with the text column older clients read and the API's limits on both.
 * The text column holds the names joined, so it is kept in step with every list write.
 */
const NAME_COLUMNS = {
  player_names: {
    text: 'players',
    name: RECORDING_LIMITS.player_names,
    count: RECORDING_LIMITS.player_names_count,
    textLength: RECORDING_LIMITS.players,
  },
  composer_names: {
    text: 'composer',
    name: TUNE_LIMITS.composer_names,
    count: TUNE_LIMITS.composer_names_count,
    textLength: TUNE_LIMITS.composer,
  },
  learned_from_names: {
    text: 'learned_from',
    name: TUNE_LIMITS.learned_from_names,
    count: TUNE_LIMITS.learned_from_names_count,
    textLength: TUNE_LIMITS.learned_from,
  },
} as const

type NameColumn = keyof typeof NAME_COLUMNS

/** A name list column and its text column, as one write stores them. */
export type NameFields<C extends NameColumn> = Record<C, string[]> &
  Record<(typeof NAME_COLUMNS)[C]['text'], string | null>

/**
 * The names tidied into `column`, with its text column kept in step, ready to spread into a row
 * write. Throws when the tidied names break the API's limits on the column: the API refuses such
 * a row, so it would never sync. Code points are counted, as the API counts them.
 */
export function nameFields<C extends NameColumn>(
  column: C,
  names: readonly string[],
): NameFields<C> {
  const limits = NAME_COLUMNS[column]
  const tidy = tidyNames(names)
  if (tidy.length > limits.count) {
    throw new Error(`Expected at most ${limits.count} ${column}, got ${tidy.length}`)
  }
  const longest = Math.max(0, ...tidy.map((name) => [...name].length))
  if (longest > limits.name) {
    throw new Error(
      `Expected each of ${column} to be at most ${limits.name} characters, got ${longest}`,
    )
  }
  // A computed key widens to string, so the object is rebuilt to the column's own shape.
  return { [column]: tidy, [limits.text]: nameListText(tidy, limits.textLength) } as NameFields<C>
}

/** The column every synced row has, which marks it deleted. */
type LiveRow = { deleted_at: string | null }

/**
 * Swap `from` for `to` in every live recording's players, tune's composers, and user tune's
 * learned-from names, so a misspelled name is fixed everywhere at once. A tune counts once when
 * both its composers and its learned-from names change. Throws unless `to` is one name.
 */
export async function renameName(
  db: CrosstuneDb,
  from: string,
  to: string,
): Promise<{ recordings: number; tunes: number }> {
  const { length: count } = tidyNames([to])
  // Without the names: a reported error must hold nothing that the person typed.
  if (count !== 1) throw new Error(`Expected one name to rename to, got ${count}`)
  return writeTx(db, async () => {
    const at = now()
    const recordings = await renameInRows(db.recordings, 'player_names', from, to, (row) =>
      putRow(db, 'recordings', { ...row, updated_at: at }),
    )
    const tunes = await renameInRows(db.tunes, 'composer_names', from, to, (row) =>
      putRow(db, 'tunes', { ...row, updated_at: at }),
    )
    const userTunes = await renameInRows(db.user_tunes, 'learned_from_names', from, to, (row) =>
      putRow(db, 'user_tunes', { ...row, updated_at: at }),
    )
    const tuneIds = new Set([...tunes.map((row) => row.id), ...userTunes.map((row) => row.tune_id)])
    return { recordings: recordings.length, tunes: tuneIds.size }
  })
}

/**
 * Swap `from` for `to` in `column` of every live row that holds it, passing each changed row to
 * `write`. Returns the rows as they were before the swap.
 */
async function renameInRows<C extends NameColumn, R extends Record<C, string[]> & LiveRow>(
  rows: Table<R, string>,
  column: C,
  from: string,
  to: string,
  write: (row: R) => Promise<unknown>,
): Promise<R[]> {
  const renamed: R[] = []
  const held = await rows
    .filter((row) => !row.deleted_at && row[column].some((name) => sameText(name, from)))
    .toArray()
  for (const row of held) {
    const names = replaceName(row[column], from, to)
    if (sameList(names, row[column])) continue
    await write({ ...row, ...nameFields(column, names) })
    renamed.push(row)
  }
  return renamed
}
