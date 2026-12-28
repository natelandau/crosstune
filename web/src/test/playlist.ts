import type { PlaylistTrack } from '../api/types'
import type { PlaylistOutcome } from '../sync/types'

/** One track, as the API gives it. Its link is made from its title. */
export function playlistTrack(title: string): PlaylistTrack {
  return {
    title,
    performer: 'Tommy Jarrell',
    url: `https://tidal.com/track/${encodeURIComponent(title)}`,
    key: null,
    modes: [],
    tuning: null,
    status: null,
    genre: null,
    tune_type: null,
    learned_from_names: [],
    hard_to_read: false,
    position: null,
    not_imported: [],
  }
}

/** One part of a playlist. A null `nextPosition` makes it the last one. */
export function playlistPart(
  titles: readonly string[],
  nextPosition: string | null,
  name: string | null = null,
): PlaylistOutcome {
  return { kind: 'ok', name, tracks: titles.map(playlistTrack), nextPosition }
}
