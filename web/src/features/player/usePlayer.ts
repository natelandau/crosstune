import { createContext, useContext } from 'react'
import type { PlayerItem } from '../../domain/playerItem'
import type { PlaybackLoop } from './playbackEngine'
import type { PlayOrigin, PlayTransition } from './playLog'
import { PLAY, STOP } from './transportCopy'

export interface PlayOptions {
  /** The surface that asked, for the play log; omitted, it is the dock. */
  origin?: PlayOrigin
  /** Where a recording starts, on its trimmed timeline; omitted, its start. Applies only when
   * the call loads the recording, never to one already loaded. */
  at?: number
  /** The loop a recording starts repeating, which moves a start outside it to the loop's.
   * Applies only when the call loads the recording, never to one already loaded. */
  loop?: PlaybackLoop | null
  /** Asked by the recording's own page, which then owns the playback until another load:
   * leaving the page stops it. Only such a play applies the recording's saved Speed, Pitch,
   * Isolate, and Loops; any other plays it as recorded. */
  fromPage?: boolean
  /** How the play follows the play under way, for the play history. A play that restarts the
   * recording already loaded keeps it loaded and only starts a fresh play of it. */
  transition?: PlayTransition
}

/** Where the loaded recording starts, as `play` asked. */
export interface PlayStart {
  /** On the trimmed timeline. */
  at: number
  /** The loop to repeat, in the seconds of the recording's audio as the engine holds them. */
  loop: PlaybackLoop | null
}

export const FROM_THE_START: PlayStart = { at: 0, loop: null }

export interface Player {
  item: PlayerItem | null
  start: PlayStart
  /** Where the loaded item was asked for; absent where nothing says. */
  origin?: PlayOrigin
  /** The loaded item plays with its saved settings, which only a play from its own page does. */
  appliesSavedSettings: boolean
  /** Load an item with autoplay, replacing anything loaded. */
  play: (item: PlayerItem, options?: PlayOptions) => void
  /** Unload the player. */
  close: () => void
  /**
   * The loaded link's embed is unloaded, so its sound stops, while the link stays loaded. A
   * new load always plays.
   */
  linkStopped: boolean
  /** Unload the loaded link's embed, the only way to silence a service's own player. */
  stopLink: () => void
  /** Load the stopped link's embed again, playing from its start as the service decides. */
  restartLink: () => void
  /**
   * Focus the control that last called `play`, or the page's main region when that control
   * has left the page.
   */
  returnFocus: () => void
}

export function isPlaying(player: Pick<Player, 'item'>, item: PlayerItem): boolean {
  return player.item?.kind === item.kind && player.item.id === item.id
}

/** Whether `item` is loaded and sounds: loaded, and not a link whose embed is stopped. */
export function isSounding(
  player: Pick<Player, 'item' | 'linkStopped'>,
  item: PlayerItem,
): boolean {
  return isPlaying(player, item) && !(item.kind === 'link' && player.linkStopped)
}

/** Whether the player plays recording `recordingId` from its own page, with its saved settings:
 * practice, not a list's or a row's play heard as recorded. */
export function isPracticing(
  player: Pick<Player, 'item' | 'appliesSavedSettings'>,
  recordingId: string,
): boolean {
  return isPlaying(player, { kind: 'recording', id: recordingId }) && player.appliesSavedSettings
}

/** Where `item` starts: as `play` asked while it is the loaded item, else from its start. A
 * start asked for the next item never moves one still showing until that item is read. */
export function startOf(player: Pick<Player, 'item' | 'start'>, item: PlayerItem): PlayStart {
  return isPlaying(player, item) ? player.start : FROM_THE_START
}

// Lives outside PlayerProvider.tsx so that file exports only a component, which fast
// refresh requires.
export const PlayerContext = createContext<Player | null>(null)

export function usePlayer(): Player {
  const player = useContext(PlayerContext)
  if (!player) throw new Error('usePlayer must be used inside PlayerProvider')
  return player
}

/**
 * Stop and Play for the loaded link. A service's embed pauses only from inside its own player,
 * so the player's one control unloads the embed and loads it again.
 */
export interface LinkPlayState {
  /** A link is the loaded item. */
  loaded: boolean
  /** The link's embed is loaded, so it sounds. */
  playing: boolean
  /** Stop while the link plays, Play while it is stopped. */
  label: string
  /** Stops a playing link, or plays a stopped one. */
  toggle: () => void
}

/** Read what a play control for the loaded link shows and does, so every such control agrees. */
export function useLinkPlayState(): LinkPlayState {
  const { item, linkStopped, stopLink, restartLink } = usePlayer()
  return {
    loaded: item?.kind === 'link',
    playing: !linkStopped,
    label: linkStopped ? PLAY : STOP,
    toggle: linkStopped ? restartLink : stopLink,
  }
}
