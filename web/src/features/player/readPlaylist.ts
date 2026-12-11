import { activeByPosition } from '../../commands/write'
import { getMeta } from '../../db/meta'
import { hasLocalAudio, type RecordingFile } from '../../db/recordings'
import type { CrosstuneDb } from '../../db/schema'
import type { LocalList, LocalRecording, LocalRecordingLink } from '../../db/types'
import { listShows, META_LIST_SHOW_ARCHIVED } from '../lists/useListShowArchived'
import { readListView, type ListItemView } from '../lists/useLists'
import type { PlaylistEntry } from './listSource'

/** Each tune's live recordings and links, by tune id. */
export interface TuneSources {
  recordings: ReadonlyMap<string, readonly LocalRecording[]>
  links: ReadonlyMap<string, readonly LocalRecordingLink[]>
}

export interface PlaylistMedia extends TuneSources {
  /** Recordings whose audio this device holds. */
  held: ReadonlySet<string>
}

export interface Playlist {
  name: string
  /** The tunes the list shows, in stored order. */
  entries: PlaylistEntry[]
  /** Recordings whose audio this device holds. */
  held: ReadonlySet<string>
  /** Each tune's title and the list item it is, by tune id, for every tune the list holds, shown
   * or not. A tune listed twice is its first item. */
  tunes: ReadonlyMap<string, { title: string; listItemId: string }>
}

/**
 * Each tune's live recordings, in tune-screen order (own recordings first, each group by
 * position), from one query whatever the number of tunes. A tune with none is absent.
 */
async function readTuneRecordings(
  db: CrosstuneDb,
  tuneIds: readonly string[],
): Promise<Map<string, LocalRecording[]>> {
  const rows = await db.recordings
    .where('tune_id')
    .anyOf([...new Set(tuneIds)])
    .toArray()
  const recordings = new Map<string, LocalRecording[]>()
  for (const [tuneId, group] of groupByTune(rows)) {
    // Array.sort is stable, so each group keeps its position order.
    const ordered = activeByPosition(group).sort(
      (a, b) => Number(a.origin !== 'own') - Number(b.origin !== 'own'),
    )
    recordings.set(tuneId, ordered)
  }
  return recordings
}

/**
 * Each tune's recordings, as `readTuneRecordings` orders them, and its links, from one query
 * per table whatever the number of tunes. A tune with neither is absent from both maps.
 */
export async function readTuneSources(
  db: CrosstuneDb,
  tuneIds: readonly string[],
): Promise<TuneSources> {
  const unique = [...new Set(tuneIds)]
  const [recordings, linkRows] = await Promise.all([
    readTuneRecordings(db, unique),
    db.recording_links.where('tune_id').anyOf(unique).toArray(),
  ])
  const links = new Map<string, LocalRecordingLink[]>()
  for (const [tuneId, rows] of groupByTune(linkRows)) links.set(tuneId, activeByPosition(rows))
  return { recordings, links }
}

/** `recordings`' stored files, by recording id, and which of them hold audio on this device. */
async function readFiles(
  db: CrosstuneDb,
  recordings: readonly LocalRecording[],
): Promise<{ files: Map<string, RecordingFile>; held: Set<string> }> {
  const rows = await db.recording_files.bulkGet(recordings.map((r) => r.id))
  const files = new Map<string, RecordingFile>()
  const held = new Set<string>()
  for (const [index, recording] of recordings.entries()) {
    const file = rows[index]
    if (file) files.set(recording.id, file)
    if (hasLocalAudio(file)) held.add(recording.id)
  }
  return { files, held }
}

/** A list's recordings and links, and which recordings this device holds. */
export async function readPlaylistMedia(
  db: CrosstuneDb,
  tuneIds: readonly string[],
): Promise<PlaylistMedia> {
  const sources = await readTuneSources(db, tuneIds)
  const { held } = await readFiles(db, [...sources.recordings.values()].flat())
  return { ...sources, held }
}

function groupByTune<T extends { tune_id?: string | null }>(rows: readonly T[]): Map<string, T[]> {
  const groups = new Map<string, T[]>()
  for (const row of rows) {
    if (!row.tune_id) continue
    const group = groups.get(row.tune_id)
    if (group) group.push(row)
    else groups.set(row.tune_id, [row])
  }
  return groups
}

/** One entry per row, in the rows' order, each with its user tune's pin. */
export function playlistEntries(
  rows: readonly ListItemView[],
  media: PlaylistMedia,
): PlaylistEntry[] {
  return rows.map(({ tune, userTune }) => ({
    tuneId: tune.id,
    pin: {
      recordingId: userTune.play_recording_id ?? null,
      linkId: userTune.play_link_id ?? null,
    },
    recordings: media.recordings.get(tune.id) ?? [],
    links: media.links.get(tune.id) ?? [],
  }))
}

/** A tune page's sources, in the order the page shows them. */
export interface TuneQueue {
  tuneId: string
  /** The tune's title. */
  name: string
  /** Own recordings before imported ones, each group by position. */
  recordings: readonly LocalRecording[]
  /** By position, after every recording. */
  links: readonly LocalRecordingLink[]
  /** Recordings whose audio this device holds. */
  held: ReadonlySet<string>
  /** The recordings' stored files, by recording id. */
  files: ReadonlyMap<string, RecordingFile>
}

/** What tune `tuneId`'s page shows to play now, read fresh, or null when the tune is gone. */
export async function readTuneQueue(db: CrosstuneDb, tuneId: string): Promise<TuneQueue | null> {
  const tune = await db.tunes.get(tuneId)
  if (!tune || tune.deleted_at) return null
  const sources = await readTuneSources(db, [tuneId])
  const recordings = sources.recordings.get(tuneId) ?? []
  const { files, held } = await readFiles(db, recordings)
  return {
    tuneId,
    name: tune.title,
    recordings,
    links: sources.links.get(tuneId) ?? [],
    held,
    files,
  }
}

/** What a list can play now, read fresh, or null when the list is gone. */
export async function readPlaylist(db: CrosstuneDb, listId: string): Promise<Playlist | null> {
  const view = await readListView(db, listId)
  if (!view) return null
  return (await playlistsOf(db, [view])).get(listId) ?? null
}

/** What each live list can play now, keyed by list id, from one read of every tune's sources. */
export async function readPlaylists(db: CrosstuneDb): Promise<Map<string, Playlist>> {
  const lists = await db.lists.toArray()
  const views = await Promise.all(
    lists.filter((list) => !list.deleted_at).map((list) => readListView(db, list.id)),
  )
  return playlistsOf(
    db,
    views.filter((view) => view !== null),
  )
}

async function playlistsOf(
  db: CrosstuneDb,
  views: readonly { list: LocalList; items: ListItemView[] }[],
): Promise<Map<string, Playlist>> {
  const showArchived = (await getMeta(db, META_LIST_SHOW_ARCHIVED, false)) === true
  const shown = views.map((view) => ({
    list: view.list,
    items: view.items,
    rows: view.items.filter((v) => listShows(v, showArchived)),
  }))
  const media = await readPlaylistMedia(
    db,
    shown.flatMap(({ rows }) => rows.map((v) => v.tune.id)),
  )
  return new Map(
    shown.map(({ list, items, rows }) => [
      list.id,
      {
        name: list.name,
        entries: playlistEntries(rows, media),
        held: media.held,
        tunes: tunesOf(items),
      },
    ]),
  )
}

function tunesOf(
  items: readonly ListItemView[],
): Map<string, { title: string; listItemId: string }> {
  const tunes = new Map<string, { title: string; listItemId: string }>()
  for (const { item, tune } of items) {
    if (!tunes.has(tune.id)) tunes.set(tune.id, { title: tune.title, listItemId: item.id })
  }
  return tunes
}
