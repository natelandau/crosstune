import { useAnalytics } from '../../usage/AnalyticsProvider'
import type { Presentation, Queue, Source } from '../../usage/events'
import { useLatest } from '../../ui/useLatest'
import { analyticsQueueOf, usePlaybackQueue } from './usePlaybackQueue'
import { usePlayer } from './usePlayer'

/**
 * The reports for opening the player's surfaces. A person's open sends them, never a surface
 * that returns from stored state. Each reads the queue and item as they are when it runs.
 */
export function usePlayerReports(): {
  playerOpened: (presentation: Presentation) => void
  upNextOpened: () => void
} {
  const analytics = useAnalytics()
  const { active } = usePlaybackQueue()
  const player = usePlayer()
  const latestRef = useLatest({ analytics, active, player })
  return {
    playerOpened: (presentation) => {
      const { analytics, active, player } = latestRef.current
      const queue: Queue = active ? analyticsQueueOf(active.source) : 'single'
      const source: Source = active?.source.kind ?? player.origin?.report?.source ?? 'player'
      analytics.send('player_opened', { presentation, queue, source })
    },
    upNextOpened: () => {
      const { analytics, active } = latestRef.current
      if (!active) return
      analytics.send('up_next_opened', {
        queue: analyticsQueueOf(active.source),
      })
    },
  }
}
