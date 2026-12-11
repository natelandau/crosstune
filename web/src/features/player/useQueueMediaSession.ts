import { useEffect } from 'react'
import { deviceMediaSession, setActionHandler } from './mediaSession'
import { usePlaybackEngine } from './PlaybackEngineProvider'
import type { PlaybackQueue } from './usePlaybackQueue'

/**
 * Lets the lock screen and media keys step the playback queue. The queue owns next and previous
 * track whatever item plays, an embed included, which has no audio in the engine. The engine
 * owns every other action. The artist the lock screen shows is the source's name.
 */
export function useQueueMediaSession({ active, next, previous }: PlaybackQueue): void {
  const engine = usePlaybackEngine()
  const canGoNext = active?.canGoNext ?? false
  const canGoPrevious = active?.canGoPrevious ?? false
  const name = active?.name ?? null

  useEffect(() => {
    const session = deviceMediaSession()
    if (!session) return
    const fromSystem = (act: () => void) => () => {
      engine.noteSystemAction()
      act()
    }
    if (canGoNext) setActionHandler(session, 'nexttrack', fromSystem(next))
    if (canGoPrevious) setActionHandler(session, 'previoustrack', fromSystem(previous))
    return () => {
      setActionHandler(session, 'nexttrack', null)
      setActionHandler(session, 'previoustrack', null)
    }
  }, [engine, canGoNext, canGoPrevious, next, previous])

  useEffect(() => {
    engine.setArtist(name)
    return () => engine.setArtist(null)
  }, [engine, name])
}
