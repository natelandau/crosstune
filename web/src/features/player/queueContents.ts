import type { CrosstuneDb } from '../../db/schema'
import type { PlayerItem } from '../../domain/playerItem'
import { displayTitle } from '../links/display'
import { recordingTitle } from '../recordings/recordingRow'
import {
  playerEmbeds,
  playlistSource,
  recordingPlaysNow,
  webPlaylistChoice,
  type Availability,
} from './listSource'
import { sourceKey, type QueueKey, type QueueSource } from './playQueue'
import { readPlaylist, readTuneQueue, type Playlist, type TuneQueue } from './readPlaylist'

/** What can reach a source's items now: the network, and the recordings the plan plays. */
export type Reach = Pick<Availability, 'online' | 'plays'>

/** A source as a queue reads it: its name, its keys in order, and what each key plays. */
export interface QueueContents {
  name: string
  /** Every key the source shows, in its order. */
  keys: readonly QueueKey[]
  /** What `key` plays now, or null when it cannot play, so the queue passes over it. */
  itemFor: (key: QueueKey, reach: Reach) => PlayerItem | null
  /** What Up Next names each key by. A list also names a tune it holds but does not show. */
  titles: ReadonlyMap<QueueKey, string>
  /** The list item each tune is, by key, for a move or a removal; empty for a tune. */
  listItems: ReadonlyMap<QueueKey, string>
}

/** A list's tunes, keyed by tune id, each playing the source a playing list chooses. */
export function playlistContents(playlist: Playlist): QueueContents {
  const entries = new Map(playlist.entries.map((entry) => [entry.tuneId, entry]))
  return {
    name: playlist.name,
    keys: [...entries.keys()],
    titles: new Map([...playlist.tunes].map(([tuneId, tune]) => [tuneId, tune.title])),
    listItems: new Map([...playlist.tunes].map(([tuneId, tune]) => [tuneId, tune.listItemId])),
    itemFor: (key, reach) => {
      const entry = entries.get(key)
      if (!entry) return null
      return playlistSource({
        ...entry,
        ...webPlaylistChoice({ ...reach, hasAudio: (id) => playlist.held.has(id) }),
      })
    },
  }
}

/**
 * A tune page's recordings, then its links. A recording plays as a list's does. A link plays
 * online when the player can embed it; one that only opens on its own site is passed over.
 */
export function tuneContents(tune: TuneQueue): QueueContents {
  const sources = new Map<QueueKey, { item: PlayerItem; plays: (reach: Reach) => boolean }>()
  const titles = new Map<QueueKey, string>()
  for (const recording of tune.recordings) {
    const item: PlayerItem = { kind: 'recording', id: recording.id }
    const view = {
      recording,
      file: tune.files.get(recording.id),
      tuneId: tune.tuneId,
      tuneTitle: tune.name,
      tuneKey: null,
      holdsSplitAudio: false,
    }
    titles.set(sourceKey(item), recordingTitle(view, { tuneNamedAbove: true }))
    sources.set(sourceKey(item), {
      item,
      plays: (reach) =>
        reach.plays(recording.id) &&
        recordingPlaysNow(recording, tune.held.has(recording.id), reach.online),
    })
  }
  for (const link of tune.links) {
    const item: PlayerItem = { kind: 'link', id: link.id }
    titles.set(sourceKey(item), displayTitle(link))
    sources.set(sourceKey(item), { item, plays: (reach) => reach.online && playerEmbeds(link) })
  }
  return {
    name: tune.name,
    keys: [...sources.keys()],
    titles,
    listItems: new Map(),
    itemFor: (key, reach) => {
      const source = sources.get(key)
      return source?.plays(reach) ? { ...source.item } : null
    },
  }
}

/** The keys of `contents` that play now, in order. */
export function playableKeys(contents: QueueContents, reach: Reach): QueueKey[] {
  return contents.keys.filter((key) => contents.itemFor(key, reach) !== null)
}

/** What `source` can play now, read fresh, or null when it is gone. */
export async function readQueueContents(
  db: CrosstuneDb,
  source: QueueSource,
): Promise<QueueContents | null> {
  if (source.kind === 'list') {
    const playlist = await readPlaylist(db, source.listId)
    return playlist && playlistContents(playlist)
  }
  const tune = await readTuneQueue(db, source.tuneId)
  return tune && tuneContents(tune)
}
