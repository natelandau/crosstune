import { useLiveQuery } from 'dexie-react-hooks'
import { useMemo } from 'react'
import { usePlayingRecordings } from '../../billing/usePlayingRecordings'
import { useDb } from '../../db/DbProvider'
import { useOnline } from '../../sync/SyncProvider'
import { playlistSource, webPlaylistChoice } from '../player/listSource'
import { readPlaylists } from '../player/readPlaylist'

/** The ids of the lists with a tune that would play now, kept live; undefined until read. */
export function usePlayableLists(): ReadonlySet<string> | undefined {
  const db = useDb()
  const online = useOnline()
  const { plays } = usePlayingRecordings()
  const playlists = useLiveQuery(() => readPlaylists(db), [db])
  return useMemo(() => {
    if (!playlists) return undefined
    const playable = new Set<string>()
    for (const [listId, playlist] of playlists) {
      const choice = webPlaylistChoice({ online, hasAudio: (id) => playlist.held.has(id), plays })
      if (playlist.entries.some((entry) => playlistSource({ ...entry, ...choice }))) {
        playable.add(listId)
      }
    }
    return playable
  }, [playlists, online, plays])
}
