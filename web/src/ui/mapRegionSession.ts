/** An area of the map, in degrees. */
export interface MapArea {
  latitude: number
  longitude: number
  latitudeDelta: number
  longitudeDelta: number
}

/** Where the musician left the recordings map. */
export interface HeldMapRegion {
  area: MapArea
  /** The search and filters the map had then, to tell a change made since. */
  narrowing: string
  /** The place that was open, or null. */
  openKey: string | null
  /** Whether the map keeps the open place's pin in view, until the map moves for another reason. */
  followsOpenPin: boolean
}

/** The device's own position, as the map marks it. */
export interface DevicePoint {
  lat: number
  lon: number
}

// Memory alone: both are private, so they go neither into storage nor into the address.
let held: HeldMapRegion | null = null
let devicePoint: DevicePoint | null = null

export const holdMapRegion = (next: HeldMapRegion): void => void (held = next)

export const heldMapRegion = (): HeldMapRegion | null => held

/** Records a search or filters that leave no pin, so a pin that arrives later is no change to them. */
export function holdMapNarrowing(narrowing: string): void {
  if (held) held = { ...held, narrowing }
}

/** Leaves the open place's pin where it is from now on, since the map has moved away from it. */
export function stopFollowingOpenPin(): void {
  if (held?.followsOpenPin) held = { ...held, followsOpenPin: false }
}

export const holdDevicePoint = (next: DevicePoint): void => void (devicePoint = next)
export const heldDevicePoint = (): DevicePoint | null => devicePoint

/** Whoever signs in next in this tab must not inherit the previous user's map or position. */
export function clearMapRegion(): void {
  held = null
  devicePoint = null
}
