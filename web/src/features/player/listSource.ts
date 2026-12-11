import type { PlayFirst } from '../../api/vocabulary'
import { DEFAULT_PLAY_FIRST, type LocalRecording, type LocalRecordingLink } from '../../db/types'
import type { PlayerItem } from '../../domain/playerItem'
import { embedFor } from './embed'
import { chooseRowSource, NO_FULL_SONGS, type SourceLink } from './tuneSource'

export type PlaylistRecording = Pick<LocalRecording, 'id' | 'tune_id' | 'deleted_at' | 'state'>
export type PlaylistLink = Pick<
  LocalRecordingLink,
  'id' | 'tune_id' | 'deleted_at' | 'provider' | 'provider_ref' | 'url'
>

/** One tune of a list with the sources a playing list chooses from. */
export interface PlaylistEntry {
  tuneId: string
  /** The user tune's pinned recording or link. */
  pin: { recordingId: string | null; linkId: string | null }
  /** In the order the tune screen shows them. */
  recordings: readonly PlaylistRecording[]
  /** In the order the tune screen shows them. */
  links: readonly PlaylistLink[]
}

/** Whether a recording's audio, or a link's player, can play on this device now. */
export interface Availability {
  online: boolean
  /** True when this device holds the recording's audio. */
  hasAudio: (recordingId: string) => boolean
  /** Whether the plan plays a recording. */
  plays: (recordingId: string) => boolean
  /** Whether the player can play a link in its embed. */
  embeds: (link: PlaylistLink) => boolean
  /** Whether an Apple Music link plays its full song here now. */
  playsFullSong: (link: SourceLink) => boolean
}

/** What a playing list chooses by: what can play now, and the user's Play first choice. */
export type PlaylistChoice = Availability & { playFirst: PlayFirst }

/** Whether the player can play `link` in its embed, as every `Availability.embeds` asks. */
export function playerEmbeds(link: PlaylistLink): boolean {
  return embedFor(link) !== null
}

/**
 * How the web orders a tune's sources. The player plays links only in its embed, so never an
 * Apple Music full song, and Play first then never changes a choice; the default stands in for
 * the stored one.
 */
export const WEB_SOURCE_ORDER = {
  playsFullSong: NO_FULL_SONGS,
  playFirst: DEFAULT_PLAY_FIRST,
} as const satisfies Pick<PlaylistChoice, 'playsFullSong' | 'playFirst'>

/** How the web chooses what a list plays, from what can play now. */
export function webPlaylistChoice(
  availability: Pick<Availability, 'online' | 'hasAudio' | 'plays'>,
): PlaylistChoice {
  return { ...availability, embeds: playerEmbeds, ...WEB_SOURCE_ORDER }
}

export interface PlaylistReport {
  /** Tune ids in list order. */
  playable: string[]
  total: number
}

/** A recording plays now with its audio held here, or online once the server holds a copy to send. */
export function recordingPlaysNow(
  recording: { state: string },
  hasAudio: boolean,
  online: boolean,
): boolean {
  return hasAudio || (online && recording.state === 'ready')
}

/**
 * What a playing list plays for a tune, or null when it skips it: what the tune's row plays, in
 * the same order, among the sources that can play now. A recording can play with its audio held
 * here, or online once the server holds a copy to send, when the plan plays it. A link can play
 * online when the player embeds it; one that only opens on its own site never plays. A pin that
 * cannot play passes over to the next choice.
 */
export function playlistSource(input: PlaylistEntry & PlaylistChoice): PlayerItem | null {
  const { online, hasAudio, plays, embeds, playsFullSong } = input
  return chooseRowSource({
    tuneId: input.tuneId,
    pin: input.pin,
    recordings: input.recordings.filter((r) => recordingPlaysNow(r, hasAudio(r.id), online)),
    links: input.links.filter((link) => online && embeds(link)),
    playFirst: input.playFirst,
    plays,
    playsFullSong,
  })
}

/**
 * Sorts a list's tunes into those a playing list plays and those it skips.
 * `entries` are the rows the list shows, so an archived tune counts only while archived tunes
 * show.
 */
export function playlistReport(
  entries: readonly PlaylistEntry[],
  choice: PlaylistChoice,
): PlaylistReport {
  const report: PlaylistReport = { playable: [], total: entries.length }
  for (const entry of entries) {
    if (playlistSource({ ...entry, ...choice })) report.playable.push(entry.tuneId)
  }
  return report
}
