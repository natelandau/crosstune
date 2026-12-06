import {
  createContext,
  useCallback,
  useContext,
  useEffect,
  useLayoutEffect,
  useRef,
  useSyncExternalStore,
} from 'react'
import { useSettledAfterWalkthrough, useWalkthroughOpen } from '../../ui/firstRunSignal'
import { useScopeShown } from '../../ui/ShownScope'
import type { TipName } from '../../usage/events'
import { useShowingTipInput, type TipInput } from './tipCopy'

/** The tip that holds the one place a tip can show, on screen or still leaving it. */
export interface TipSlot {
  name: TipName
  phase: 'shown' | 'leaving'
}

/** What a screen's tip asks of the provider that keeps tips one at a time. */
export interface TipScheduler {
  /** The tip holding the slot, or null while none does. The same object until it changes. */
  slot(): TipSlot | null
  subscribe(listener: () => void): () => void
  /** Offers `name` the slot while its screen is ready. Returns the call that withdraws the offer. */
  claim(name: TipName): () => void
  /** Ends `name` at the person's request, starting its exit. */
  close(name: TipName): void
  /** Frees the slot once the exit of `name` has finished, so the next tip can enter. */
  finishExit(name: TipName): void
  /**
   * Frees the slot at once when the screen that shows `name` goes away, with no exit to wait for,
   * unless another copy of the tip still offers it.
   */
  leave(name: TipName): void
  /**
   * Records that a place to draw `name` is mounted, which can play its exit. Returns the call that
   * removes it. A tip counts as shown only once one is mounted. With none mounted, an ending tip
   * frees the slot at once, since no exit would ever report its end.
   */
  mountCard(name: TipName): () => void
  /**
   * Reads `text` to a screen reader from a live region that was in the page before any tip
   * showed.
   */
  announce(text: string): void
  /** Clears `text` from the live region, if it still holds it, once its card is gone. */
  withdrawAnnouncement(text: string): void
}

export const TipContext = createContext<TipScheduler | null>(null)

const NO_SUBSCRIPTION = () => () => {}

const noop = () => {}

/** What a screen needs to show its tip: whether to show it, and the calls its card makes. */
export interface ScreenTip {
  show: boolean
  /** True while the tip shows and until its exit finishes, for a screen that must hold a place for the card. */
  present: boolean
  close: () => void
  /** Pass to the `AnimatePresence` around the card, so the next tip waits for this one to go. */
  onExitComplete: () => void
  /** Call from the component that draws the card as it mounts; returns the call for its unmount. */
  mountCard: () => () => void
  /**
   * The primary pointer, read once each time the tip shows, so the card's words and what the
   * screen draws beside it, such as a row's slide, agree for the whole showing. Null while the
   * tip is gone.
   */
  input: TipInput | null
}

/**
 * Show tip `name` where the calling component sits, once it is unlocked and `ready`, the
 * walkthrough is closed, its `ShownScope` is on screen, the screen has settled, and no other tip
 * is on screen. The tip shows once. After its card has mounted, any of these ends it for good:
 * `ready` turning false, its scope hiding, or the component unmounting. Before its card mounts,
 * none of them uses the tip up.
 * @param ready The screen's own condition, such as a list holding the rows the tip explains.
 */
export function useTip(name: TipName, { ready }: { ready: boolean }): ScreenTip {
  const scheduler = useContext(TipContext)
  const walkthroughOpen = useWalkthroughOpen()
  // A hidden list pane or mode panel keeps its screen mounted, and a tip granted there would be
  // used up unseen.
  const shown = useScopeShown()
  const settled = useSettledAfterWalkthrough()

  const offered = ready && settled && !walkthroughOpen && shown
  // Whether this copy has offered the tip since it last left. Only such a copy frees the slot, so
  // a hidden copy of a tip never ends the showing another copy holds on screen.
  const hasOfferedRef = useRef(false)
  // Layout effects, which run in the commit itself: a view transition holds passive effects back
  // until it ends, and a tip could be granted in a scope that has already hidden.
  useLayoutEffect(() => {
    if (!scheduler || !offered) return
    hasOfferedRef.current = true
    return scheduler.claim(name)
  }, [scheduler, offered, name])

  // A hidden card's exit cannot be seen, so the slot frees at once rather than waiting for it.
  useLayoutEffect(() => {
    if (!scheduler || shown || !hasOfferedRef.current) return
    hasOfferedRef.current = false
    scheduler.leave(name)
  }, [scheduler, shown, name])

  useEffect(() => {
    if (!scheduler) return
    return () => {
      if (!hasOfferedRef.current) return
      hasOfferedRef.current = false
      scheduler.leave(name)
    }
  }, [scheduler, name])

  // A primitive snapshot, so a slot change about another tip does not render this screen again.
  const phase = useSyncExternalStore(scheduler?.subscribe ?? NO_SUBSCRIPTION, () => {
    const slot = scheduler?.slot()
    return slot?.name === name ? slot.phase : null
  })
  const present = phase !== null
  const input = useShowingTipInput(present)
  const close = useCallback(() => scheduler?.close(name), [scheduler, name])
  const onExitComplete = useCallback(() => scheduler?.finishExit(name), [scheduler, name])
  const mountCard = useCallback(() => scheduler?.mountCard(name) ?? noop, [scheduler, name])
  return {
    show: phase === 'shown',
    present,
    close,
    onExitComplete,
    mountCard,
    input,
  }
}
