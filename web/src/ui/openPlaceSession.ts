import { useSyncExternalStore } from 'react'

/** The place open on the recordings map: its key, and the recordings it held when last seen. */
export interface OpenPlace {
  key: string
  recordingIds: readonly string[]
}

// Memory alone: a place is private, so it goes neither into storage nor into the address.
let openPlace: OpenPlace | null = null
const listeners = new Set<() => void>()

function subscribe(listener: () => void) {
  listeners.add(listener)
  return () => void listeners.delete(listener)
}

export function setOpenPlace(next: OpenPlace | null): void {
  openPlace = next
  for (const listener of listeners) listener()
}

export function useOpenPlace(): OpenPlace | null {
  return useSyncExternalStore(subscribe, () => openPlace)
}

/** Whoever signs in next in this tab must not inherit the previous user's open place. */
export function clearOpenPlace(): void {
  setOpenPlace(null)
}
