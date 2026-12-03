import { createContext, useContext } from 'react'
import { playingRecordings, type PlayingRecordings } from './playingRecordings'

export interface PlayingRecordingsRead {
  playing: PlayingRecordings
  /** False until both the plan and the recordings have been read, or their read failed. */
  settled: boolean
}

/** Gates nothing, as an unknown plan does. */
export const UNREAD_PLAYING_RECORDINGS = playingRecordings([], null)

export const PlayingRecordingsContext = createContext<PlayingRecordingsRead>({
  playing: UNREAD_PLAYING_RECORDINGS,
  settled: true,
})

/** The recordings the plan plays, live. Every recording plays until they are read, when the read
 * fails, and outside `PlayingRecordingsProvider`. */
export function usePlayingRecordings(): PlayingRecordings {
  return useContext(PlayingRecordingsContext).playing
}

/** Whether `usePlayingRecordings` has its answer, for a control that would otherwise show and
 * then go. */
export function usePlayingRecordingsSettled(): boolean {
  return useContext(PlayingRecordingsContext).settled
}
