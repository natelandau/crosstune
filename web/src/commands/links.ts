import type { Provider } from '../api/vocabulary'
import type { CrosstuneDb } from '../db/schema'
import type { LocalRecordingLink } from '../db/types'
import type { TuningsMap } from '../domain/instruments'
import { RowGoneError, TUNE_NOT_FOUND } from './messages'
import { deleteCascading } from './cascade'
import { activeByPosition, newId, nextPosition, now, putRow, writeTx } from './write'

/** A tune's live links in position order, as the tune screen shows them. */
export async function activeLinksForTune(
  db: CrosstuneDb,
  tuneId: string,
): Promise<LocalRecordingLink[]> {
  return activeByPosition(await db.recording_links.where('tune_id').equals(tuneId).toArray())
}

export interface LinkInput {
  url: string
  provider: Provider
  provider_ref?: string | null
  title?: string | null
  artwork_url?: string | null
  key?: string | null
  mode?: string | null
  tunings?: TuningsMap
}

export async function addLink(db: CrosstuneDb, tuneId: string, link: LinkInput): Promise<string> {
  const at = now()
  const id = newId()
  await writeTx(db, async () => {
    const tune = await db.tunes.get(tuneId)
    if (!tune || tune.deleted_at) throw new RowGoneError(TUNE_NOT_FOUND)
    const existing = await db.recording_links.where('tune_id').equals(tuneId).toArray()
    const active = existing.filter((l) => !l.deleted_at)
    await putRow(db, 'recording_links', {
      id,
      created_at: at,
      updated_at: at,
      deleted_at: null,
      server_seq: 0,
      tune_id: tuneId,
      url: link.url.trim(),
      provider: link.provider,
      provider_ref: link.provider_ref ?? null,
      title: link.title ?? null,
      artwork_url: link.artwork_url ?? null,
      key: link.key ?? null,
      mode: link.mode ?? null,
      tunings: link.tunings ?? {},
      position: nextPosition(active),
    })
  })
  return id
}

export async function removeLink(db: CrosstuneDb, linkId: string): Promise<void> {
  const at = now()
  await writeTx(db, async () => {
    await deleteCascading(db, 'recording_links', linkId, at)
  })
}
