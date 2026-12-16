import { RECORDING_LIMITS, TUNE_LIMITS } from '../api/vocabulary'
import type { CrosstuneDb } from '../db/schema'
import type { LocalRecording, LocalTune, LocalUserTune } from '../db/types'
import { nameListText, replaceName, sameName, tidyNames } from '../text/names'
import { now, putRow, writeTx } from './write'

/** A recording's players, tidied, with the text column that older clients read kept in step. */
export function playerFields(
  names: readonly string[],
): Pick<LocalRecording, 'player_names' | 'players'> {
  const player_names = tidyNames(names)
  return { player_names, players: nameListText(player_names, RECORDING_LIMITS.players) }
}

/** A tune's composers, tidied, with the text column that older clients read kept in step. */
export function composerFields(
  names: readonly string[],
): Pick<LocalTune, 'composer_names' | 'composer'> {
  const composer_names = tidyNames(names)
  return { composer_names, composer: nameListText(composer_names, TUNE_LIMITS.composer) }
}

/** Who a tune was learned from, tidied, with the text column older clients read kept in step. */
export function learnedFromFields(
  names: readonly string[],
): Pick<LocalUserTune, 'learned_from_names' | 'learned_from'> {
  const learned_from_names = tidyNames(names)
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
