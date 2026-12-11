import { createContext, useContext, useSyncExternalStore } from 'react'
import { createStoredValue, onOtherTabWrite } from '../../platform/storage'

/** Where this device keeps whether the Now Playing panel is open: `open` or `closed`. */
export const NOW_PLAYING_PANEL_KEY = 'crosstune.nowPlayingPanel'

const OPEN = 'open'
const CLOSED = 'closed'

function createPanelStore() {
  return createStoredValue({
    key: NOW_PLAYING_PANEL_KEY,
    parse: (raw) => raw === OPEN,
    serialize: (open: boolean) => (open ? OPEN : CLOSED),
  })
}

// Per device, like a list's sort, so it lives in local storage and outlasts sign-out.
let panelOpen = createPanelStore()
if (typeof window !== 'undefined')
  onOtherTabWrite([NOW_PLAYING_PANEL_KEY], () => panelOpen.reload())

/** Forget the choice held in memory, so each test reads storage afresh. */
export function resetNowPlayingPanelForTest(): void {
  panelOpen = createPanelStore()
}

/** Whether the person last left the Now Playing panel open on this device. */
export function useNowPlayingPanelOpen(): boolean {
  return useSyncExternalStore(
    (listener) => panelOpen.subscribe(listener),
    () => panelOpen.get(),
  )
}

/** Opens or closes the Now Playing panel, and keeps the choice for the next visit. */
export function setNowPlayingPanelOpen(open: boolean): void {
  panelOpen.set(open)
}

/** The `data-focus-key` of the bar's button that opens and closes the panel. */
export const PANEL_BUTTON_FOCUS_KEY = 'now-playing-panel'

/** The bar's panel button, or null while the bar shows none, such as on a recording's page. */
export function panelButton(): HTMLElement | null {
  return document.querySelector<HTMLElement>(
    `[data-now-playing] [data-focus-key="${PANEL_BUTTON_FOCUS_KEY}"]`,
  )
}

/**
 * The element the shell gives the Now Playing panel, beside its content column on wide; null
 * on the phone and split, which have no room for it.
 */
export const NowPlayingPanelSlotContext = createContext<HTMLElement | null>(null)

export function useNowPlayingPanelSlot(): HTMLElement | null {
  return useContext(NowPlayingPanelSlotContext)
}
