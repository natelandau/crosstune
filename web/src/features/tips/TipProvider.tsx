import {
  useEffect,
  useLayoutEffect,
  useMemo,
  useState,
  type Dispatch,
  type ReactNode,
  type SetStateAction,
} from 'react'
import { useAnalytics } from '../../usage/AnalyticsProvider'
import type { AnalyticsClient } from '../../usage/client'
import { APP_TIPS, type SentEvent, type TipName } from '../../usage/events'
import { onOtherTabWrite } from '../../platform/storage'
import { createTipStore, type TipStore } from './tipStore'
import { TIP_RULES, tipStorageKey } from './tips'
import { FIRST_RUN_MOTION } from '../../theme/motion'
import { TipContext, type TipScheduler, type TipSlot } from './useTip'

/**
 * Keeps one slot for tips: the first ready screen whose tip may show takes it, and the next waits
 * until it has left. A tip counts as shown, and never shows again, only once a card for it has
 * mounted. A granted tip whose card never mounts, or whose last card goes, gives the slot up after
 * `FIRST_RUN_MOTION.tipCardWaitMs`, so a screen that hides its card cannot hold every other tip
 * back. Applies each sent event to the tips it unlocks or ends.
 */
function createTipScheduler(
  store: TipStore,
  analytics: AnalyticsClient,
  setAnnouncement: Dispatch<SetStateAction<string>>,
): TipScheduler & { handle: (...event: SentEvent) => void; watchCards: () => () => void } {
  // How many mounted copies offer each tip, in the order the screens first offered them, so the
  // earliest offer shows first and one copy's withdrawal leaves another copy's offer standing.
  const claims = new Map<TipName, number>()
  const mountedCards = new Map<TipName, number>()
  // Granted, but no card mounted in time: passed over until a card mounts or the screen offers
  // the tip again.
  const withheld = new Set<TipName>()
  const listeners = new Set<() => void>()
  let slot: TipSlot | null = null
  // Whether a card has mounted since the slot holder was granted.
  let seen = false
  let cardWait: ReturnType<typeof setTimeout> | undefined

  const setSlot = (next: TipSlot | null) => {
    slot = next
    for (const listener of [...listeners]) listener()
  }

  const stopCardWait = () => {
    clearTimeout(cardWait)
    cardWait = undefined
  }

  const markSeen = (name: TipName) => {
    seen = true
    stopCardWait()
    store.markDone(name)
    analytics.send('tip_shown', { tip: name })
  }

  // A card can mount commits after the grant, as a list draws a new item, or go and come back as
  // a row is redrawn, so the slot waits before it gives up on one.
  const waitForCard = () => {
    stopCardWait()
    cardWait = setTimeout(() => {
      cardWait = undefined
      if (slot?.phase !== 'shown' || mountedCards.has(slot.name)) return
      if (!seen) withheld.add(slot.name)
      free()
    }, FIRST_RUN_MOTION.tipCardWaitMs)
  }

  const grant = () => {
    if (slot) return
    const name = [...claims.keys()].find(
      (claimed) => !withheld.has(claimed) && store.isEligible(claimed),
    )
    if (!name) return
    seen = false
    setSlot({ name, phase: 'shown' })
    if (mountedCards.has(name)) markSeen(name)
    else waitForCard()
  }

  const free = () => {
    stopCardWait()
    setSlot(null)
    grant()
  }

  // A tip whose card is gone, such as one under a row that was removed, has no exit to wait for.
  const endShown = (name: TipName) => {
    if (slot?.name !== name || slot.phase !== 'shown') return
    if (mountedCards.has(name)) setSlot({ name, phase: 'leaving' })
    else free()
  }

  return {
    slot: () => slot,
    subscribe(listener) {
      listeners.add(listener)
      return () => void listeners.delete(listener)
    },
    claim(name) {
      claims.set(name, (claims.get(name) ?? 0) + 1)
      withheld.delete(name)
      grant()
      return () => {
        const left = (claims.get(name) ?? 1) - 1
        if (left > 0) {
          claims.set(name, left)
          return
        }
        claims.delete(name)
        endShown(name)
      }
    },
    close(name) {
      if (slot?.name !== name || slot.phase !== 'shown') return
      endShown(name)
      analytics.send('tip_closed', { tip: name })
    },
    finishExit(name) {
      if (slot?.name !== name || slot.phase !== 'leaving') return
      free()
    },
    leave(name) {
      // Another copy of the tip still offers it, and its card still shows.
      if (slot?.name !== name || claims.has(name)) return
      free()
    },
    mountCard(name) {
      mountedCards.set(name, (mountedCards.get(name) ?? 0) + 1)
      if (slot?.name === name && slot.phase === 'shown' && !seen) markSeen(name)
      if (withheld.delete(name)) grant()
      return () => {
        const left = (mountedCards.get(name) ?? 1) - 1
        if (left > 0) mountedCards.set(name, left)
        else mountedCards.delete(name)
        if (left > 0 || slot?.name !== name) return
        if (slot.phase === 'shown') waitForCard()
        // An exit whose card is gone never reports its end.
        else free()
      }
    },
    announce: (text) => setAnnouncement(text),
    // A newer tip's words, announced while this card's exit still plays, stay.
    withdrawAnnouncement: (text) => setAnnouncement((current) => (current === text ? '' : current)),
    watchCards() {
      if (slot?.phase === 'shown' && !mountedCards.has(slot.name) && !cardWait) waitForCard()
      return stopCardWait
    },
    handle(...event) {
      for (const name of APP_TIPS) {
        if (TIP_RULES[name].endsOn(...event)) {
          endShown(name)
          store.markDone(name)
        }
        if (TIP_RULES[name].unlocksOn(...event)) store.unlock(name)
      }
      grant()
    },
  }
}

/**
 * Give the screens below one-time tips for `userId`, the signed-in user. Mount it under the walkthrough's
 * signal and the analytics client, since tips unlock on the events the app sends.
 */
export function TipProvider({ userId, children }: { userId: string; children: ReactNode }) {
  const analytics = useAnalytics()
  const [announcement, setAnnouncement] = useState('')
  const store = useMemo(() => createTipStore(userId), [userId])
  const scheduler = useMemo(
    () => createTipScheduler(store, analytics, setAnnouncement),
    [store, analytics],
  )

  useEffect(() => onOtherTabWrite([tipStorageKey(userId)], store.reload), [store, userId])

  // A layout effect, so the provider hears an event a screen sends from its own mount effect.
  useLayoutEffect(
    () =>
      // An event's name and properties arrive as a matched pair; the tuple restores that pairing.
      analytics.onEvent((name, props) => scheduler.handle(...([name, props] as SentEvent))),
    [analytics, scheduler],
  )

  // Stops the card wait as the provider goes, and starts it again on a remount.
  useEffect(() => scheduler.watchCards(), [scheduler])

  return (
    <TipContext value={scheduler}>
      {children}
      {/* Mounted for the provider's life: a live region announces only what changes inside it
          after it is in the page, so a region that mounts with its tip may go unheard. */}
      <div role="status" className="sr-only">
        {announcement}
      </div>
    </TipContext>
  )
}
