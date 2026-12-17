import { RECORDING_LIMITS, TUNE_LIMITS } from '../api/vocabulary'
import type { CrosstuneDb } from '../db/schema'
import type { LocalRecording, LocalTune, LocalUserTune } from '../db/types'
import { nameListText, replaceName, sameName, tidyNames } from '../text/names'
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
 * The names tidied, or an error when they break the API's limits on `field`: the API refuses such
 * a row, so it would never sync. Code points are counted, as the API counts them.
 */
function tidyWithinLimits(
  names: readonly string[],
  field: string,
  limits: { name: number; count: number },
): string[] {
  const tidy = tidyNames(names)
  if (tidy.length > limits.count) {
    throw new Error(`Expected at most ${limits.count} ${field}, got ${tidy.length}`)
  }
  const long = tidy.find((name) => [...name].length > limits.name)
  if (long !== undefined) {
    throw new Error(
      `Expected each of ${field} to be at most ${limits.name} characters, got ${JSON.stringify(long)}`,
    )
  }
  return tidy
}

/** A recording's players, tidied, with the text column that older clients read kept in step. */
export function playerFields(
  names: readonly string[],
): Pick<LocalRecording, 'player_names' | 'players'> {
  const player_names = tidyWithinLimits(names, 'player_names', {
    name: RECORDING_LIMITS.player_names,
    count: RECORDING_LIMITS.player_names_count,
  })
  return { player_names, players: nameListText(player_names, RECORDING_LIMITS.players) }
}

/** A tune's composers, tidied, with the text column that older clients read kept in step. */
export function composerFields(
  names: readonly string[],
): Pick<LocalTune, 'composer_names' | 'composer'> {
  const composer_names = tidyWithinLimits(names, 'composer_names', {
    name: TUNE_LIMITS.composer_names,
    count: TUNE_LIMITS.composer_names_count,
  })
  return { composer_names, composer: nameListText(composer_names, TUNE_LIMITS.composer) }
}

/** Who a tune was learned from, tidied, with the text column older clients read kept in step. */
export function learnedFromFields(
  names: readonly string[],
): Pick<LocalUserTune, 'learned_from_names' | 'learned_from'> {
  const learned_from_names = tidyWithinLimits(names, 'learned_from_names', {
    name: TUNE_LIMITS.learned_from_names,
    count: TUNE_LIMITS.learned_from_names_count,
  })
  return {
    learned_from_names,
    learned_from: nameListText(learned_from_names, TUNE_LIMITS.learned_from),
  }
}

function sameList(a: readonly string[], b: readonly string[]): boolean {
  return a.length === b.length && a.every((name, index) => name === b[index])
}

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
  if (tidyNames([to]).length !== 1) {
    throw new Error(`Expected one name to rename to, got ${JSON.stringify(to)}`)
  }
  const holds = (names: readonly string[]) => names.some((name) => sameName(name, from))
  return writeTx(db, async () => {
    const at = now()
    let recordings = 0
    const tuneIds = new Set<string>()

    for (const row of await db.recordings
      .filter((r) => !r.deleted_at && holds(r.player_names))
      .toArray()) {
      const names = replaceName(row.player_names, from, to)
      if (sameList(names, row.player_names)) continue
      await putRow(db, 'recordings', { ...row, ...playerFields(names), updated_at: at })
      recordings += 1
    }

    for (const row of await db.tunes
      .filter((t) => !t.deleted_at && holds(t.composer_names))
      .toArray()) {
      const names = replaceName(row.composer_names, from, to)
      if (sameList(names, row.composer_names)) continue
      await putRow(db, 'tunes', { ...row, ...composerFields(names), updated_at: at })
      tuneIds.add(row.id)
    }

    for (const row of await db.user_tunes
      .filter((u) => !u.deleted_at && holds(u.learned_from_names))
      .toArray()) {
      const names = replaceName(row.learned_from_names, from, to)
      if (sameList(names, row.learned_from_names)) continue
      await putRow(db, 'user_tunes', { ...row, ...learnedFromFields(names), updated_at: at })
      tuneIds.add(row.tune_id)
    }

    return { recordings, tunes: tuneIds.size }
  })
}
