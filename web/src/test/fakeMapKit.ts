import type {
  MapKit,
  MapKitCoordinate,
  MapKitEvent,
  MapKitPlace,
  MapKitRegion,
  PointsOfInterestRequest,
} from '../platform/mapkit'

export interface FakeMapKitOptions {
  /** What a points-of-interest search resolves with. */
  places?: MapKitPlace[]
  /** Makes the search reject. */
  searchFails?: boolean
  /** Makes the map constructor throw. */
  mapFails?: boolean
  /** Makes adding the pin or circle throw, after the map exists. */
  decorationFails?: boolean
  /** Makes moving the map throw, with the refused value in the message as MapKit's own have. */
  moveFails?: boolean
  /** Makes MapKit answer `init` with this error status instead of configuring itself. */
  initError?: string
  /** Held at the start of each search until it resolves. */
  holdSearch?: () => Promise<void>
}

/** The name of the link that Apple's terms keep in view, and of the mark beside it. */
export const APPLE_LEGAL_LINK = 'Legal'
export const APPLE_MAPS_MARK = 'Apple Maps'

interface Recorded {
  maps: {
    element: HTMLElement
    options: Record<string, unknown>
    region: MapKitRegion
    destroyed: boolean
  }[]
  annotations: unknown[]
  overlays: { center: unknown; radius: number }[]
  searches: { center: unknown; radius: number; filter: unknown }[]
  /** The items of each `showItems` call, oldest first. */
  shownItems: unknown[][]
  inits: number
}

/**
 * Draws Apple's mark and link where MapKit JS 5.81.60 does, in points from the map's foot. They
 * come after the pins in the Tab order.
 */
function drawAppleMark(map: HTMLElement): HTMLElement[] {
  if (getComputedStyle(map).position === 'static') map.style.position = 'relative'
  const mark = document.createElement('span')
  mark.setAttribute('role', 'img')
  mark.setAttribute('aria-label', APPLE_MAPS_MARK)
  mark.style.cssText = 'position:absolute;left:9px;bottom:8px;width:55px;height:16px'
  const legal = document.createElement('a')
  legal.href = 'https://example.com/legal'
  legal.target = '_blank'
  legal.textContent = APPLE_LEGAL_LINK
  legal.style.cssText =
    'position:absolute;left:67px;bottom:7px;width:35px;height:16px;overflow:hidden'
  map.append(mark, legal)
  return [mark, legal]
}

/** How long MapKit's own animation of a new region takes. */
const ANIMATION_MS = 250
const CLOSEST_ZOOM = 24
const TILE_PT = 256

/** How far down the map a latitude is, as a fraction of the world's height. */
const mercatorY = (latitude: number) =>
  0.5 - Math.asinh(Math.tan((latitude * Math.PI) / 180)) / (2 * Math.PI)
const latitudeOf = (y: number) => (Math.atan(Math.sinh((0.5 - y) * 2 * Math.PI)) * 180) / Math.PI

/** How many degrees of latitude a stretch of the map shows, by its middle and height. */
const latitudesIn = (middle: number, height: number) =>
  latitudeOf(middle - height / 2) - latitudeOf(middle + height / 2)

/**
 * The height, as a fraction of the world's, that shows `latitudes` with `middle` in its middle.
 * MapKit searches for it too, so the region it reports gives back the same view when set.
 */
function heightOf(middle: number, latitudes: number): number {
  let [low, high] = [0, 1]
  for (let step = 0; step < 60; step++) {
    const height = (low + high) / 2
    if (latitudesIn(middle, height) < latitudes) low = height
    else high = height
  }
  return high
}

/** The zoom that shows all of `span` in a map of this size, within MapKit's limits. */
function zoomFor({ center, span }: MapKitRegion, width: number, height: number): number {
  const shown = heightOf(mercatorY(center.latitude), span.latitudeDelta)
  const world = Math.min((width * 360) / span.longitudeDelta, height / shown)
  const widest = Math.ceil(Math.log2(Math.max(width, height) / TILE_PT))
  return Math.min(CLOSEST_ZOOM, Math.max(widest, Math.log2(world / TILE_PT)))
}

/** The region a map of this size shows at a zoom, as MapKit reports it. */
function regionAt(center: MapKitCoordinate, zoom: number, width: number, height: number) {
  const world = TILE_PT * 2 ** zoom
  const y = mercatorY(center.latitude)
  const degrees = (width * 360) / world
  return {
    center,
    span: {
      latitudeDelta: latitudesIn(y, height / world),
      // MapKit subtracts the west edge from the east, which are one line on a whole world.
      longitudeDelta: degrees >= 360 ? 0 : degrees,
    },
  }
}

/** A fake for the MapKit JS global that records what the code under test does with it. */
export function fakeMapKit(options: FakeMapKitOptions = {}): {
  mapkit: MapKit
  seen: Recorded
  /** Fires a MapKit event, as MapKit does for a configuration or an error. */
  dispatch: (type: string, event?: MapKitEvent) => void
  /** How many listeners an event type has now. */
  listenerCount: (type: string) => number
  /**
   * Moves the newest map's center as a drag does, firing the events MapKit fires. `settle: false`
   * stops before the region finishes changing.
   */
  moveMap: (lat: number, lon: number, options?: { settle?: boolean }) => void
  /** Zooms the newest map as a pinch does; `factor` 2 shows half as much. */
  zoomMap: (factor: number) => void
  /** How many listeners the newest map has. */
  mapListenerCount: () => number
  /** Taps the newest map on neither a pin nor a control. */
  tapMap: () => void
} {
  const listeners = new Map<string, Set<(event: MapKitEvent) => void>>()
  const dispatch = (type: string, event: MapKitEvent = {}) =>
    [...(listeners.get(type) ?? [])].forEach((listener) => listener(event))
  const fails = options
  const seen: Recorded = {
    maps: [],
    annotations: [],
    overlays: [],
    searches: [],
    shownItems: [],
    inits: 0,
  }
  const mapkit = {
    addEventListener: (type: string, listener: (event: MapKitEvent) => void) => {
      listeners.set(type, (listeners.get(type) ?? new Set()).add(listener))
    },
    removeEventListener: (type: string, listener: (event: MapKitEvent) => void) => {
      listeners.get(type)?.delete(listener)
    },
    init: () => {
      seen.inits += 1
      // MapKit answers a configuration after `init` returns.
      queueMicrotask(() =>
        options.initError
          ? dispatch('error', { status: options.initError })
          : dispatch('configuration-change', { status: 'Initialized' }),
      )
    },
    Coordinate: class {
      constructor(
        readonly latitude: number,
        readonly longitude: number,
      ) {}
    },
    CoordinateSpan: class {
      constructor(
        readonly latitudeDelta: number,
        readonly longitudeDelta: number,
      ) {}
    },
    CoordinateRegion: class {
      constructor(
        readonly center: unknown,
        readonly span: unknown,
      ) {}
    },
    Style: class {
      constructor(readonly options: Record<string, unknown>) {}
    },
    MarkerAnnotation: class {
      constructor(readonly coordinate: unknown) {}
    },
    // A custom annotation draws the element its factory makes, as MapKit puts it on the map.
    Annotation: class {
      readonly element: HTMLElement
      constructor(
        readonly coordinate: unknown,
        factory: (coordinate: unknown, options: unknown) => HTMLElement,
        readonly options: Record<string, unknown> = {},
      ) {
        this.element = factory(coordinate, options)
      }
    },
    Padding: class {
      constructor(
        readonly top: number,
        readonly right: number,
        readonly bottom: number,
        readonly left: number,
      ) {}
    },
    CircleOverlay: class {
      constructor(
        readonly center: unknown,
        readonly radius: number,
      ) {}
    },
    Map: class {
      /** The last region set, which stands until the map has a size to fit it to. */
      private wanted: MapKitRegion | null = null
      private camera: { center: MapKitCoordinate; zoom: number } | null = null
      private animation: ReturnType<typeof setTimeout> | null = null
      private annotations: unknown[] = []
      private appleMark: HTMLElement[]
      destroyed = false
      listeners = new Map<string, Set<() => void>>()
      constructor(
        readonly element: HTMLElement,
        readonly options: Record<string, unknown>,
      ) {
        if (fails.mapFails) throw new Error('map failed')
        seen.maps.push(this)
        // Pins stack from the top left here, so this keeps them clear of what floats there.
        element.style.padding = '64px 0 0 24px'
        this.appleMark = drawAppleMark(element)
      }
      addAnnotation(annotation: unknown) {
        if (fails.decorationFails) throw new Error('annotation failed')
        seen.annotations.push(annotation)
        this.annotations.push(annotation)
        const element = (annotation as { element?: unknown }).element
        if (element instanceof HTMLElement) {
          // MapKit puts a new pin on the page at its next frame.
          requestAnimationFrame(() => {
            if (this.annotations.includes(annotation)) this.appleMark[0]?.before(element)
          })
        }
        return annotation
      }
      addOverlay(overlay: { center: unknown; radius: number }) {
        if (fails.decorationFails) throw new Error('overlay failed')
        seen.overlays.push(overlay)
        return overlay
      }
      removeAnnotation(annotation: unknown) {
        if (this.destroyed) throw new TypeError("Cannot read properties of null (reading 'public')")
        this.takeOff(annotation)
      }
      private takeOff(annotation: unknown) {
        this.annotations = this.annotations.filter((shown) => shown !== annotation)
        seen.annotations = seen.annotations.filter((shown) => shown !== annotation)
        const element = (annotation as { element?: unknown }).element
        if (element instanceof HTMLElement) element.remove()
      }
      showItems(items: unknown[]) {
        seen.shownItems.push(items)
        return items
      }
      removeOverlay(overlay: unknown) {
        seen.overlays = seen.overlays.filter((shown) => shown !== overlay)
      }
      private get size() {
        return { width: this.element.clientWidth, height: this.element.clientHeight }
      }
      get region(): MapKitRegion {
        const { width, height } = this.size
        if (this.wanted && width > 0 && height > 0) {
          const zoom = zoomFor(this.wanted, width, height)
          this.camera = { center: this.wanted.center, zoom }
          this.wanted = null
        }
        if (this.wanted) return this.wanted
        if (!this.camera) {
          return {
            center: { latitude: 0, longitude: 0 },
            span: { latitudeDelta: 0, longitudeDelta: 0 },
          }
        }
        return regionAt(this.camera.center, this.camera.zoom, width, height)
      }
      set region(region: MapKitRegion) {
        this.setRegionAnimated(region, false)
      }
      setRegionAnimated(region: MapKitRegion, animate = true) {
        if (fails.moveFails) {
          throw new TypeError(`[MapKit] Expected a region, but got \`${region.center.latitude}\``)
        }
        const { width, height } = this.size
        if (width === 0 || height === 0) {
          this.wanted = region
          return this
        }
        // The next frame of a running animation overwrites any region set during it.
        if (this.animation !== null) return this
        const before = this.region
        const target = { center: region.center, zoom: zoomFor(region, width, height) }
        const isSame =
          this.camera?.zoom === target.zoom &&
          before.center.latitude === target.center.latitude &&
          before.center.longitude === target.center.longitude
        if (isSame) return this
        const isZoom = this.camera?.zoom !== target.zoom
        this.dispatch('region-change-start')
        const arrive = () => {
          this.camera = target
          this.animation = null
          this.dispatch('region-change-end')
          if (isZoom) this.dispatch('zoom-end')
        }
        if (animate) this.animation = setTimeout(arrive, ANIMATION_MS)
        else arrive()
        return this
      }
      get center() {
        return this.region.center
      }
      /** Puts the camera at a point the musician dragged to, or a zoom they pinched to. */
      place({ center, factor = 1 }: { center?: MapKitCoordinate; factor?: number }) {
        const shown = this.region.center
        this.camera = {
          center: center ?? shown,
          zoom: Math.min(CLOSEST_ZOOM, (this.camera?.zoom ?? 0) + Math.log2(factor)),
        }
        this.wanted = null
      }
      addEventListener(type: string, listener: () => void) {
        this.listeners.set(type, (this.listeners.get(type) ?? new Set()).add(listener))
      }
      removeEventListener(type: string, listener: () => void) {
        this.listeners.get(type)?.delete(listener)
      }
      dispatch(type: string) {
        ;[...(this.listeners.get(type) ?? [])].forEach((listener) => listener())
      }
      destroy() {
        this.destroyed = true
        for (const element of this.appleMark) element.remove()
        for (const annotation of this.annotations) this.takeOff(annotation)
        if (this.animation !== null) clearTimeout(this.animation)
      }
    },
    PointOfInterestCategory: { MusicVenue: 'MusicVenue', Cafe: 'Cafe', Restaurant: 'Restaurant' },
    PointOfInterestFilter: { including: (categories: string[]) => ({ including: categories }) },
    PointsOfInterestSearch: class {
      // MapKit JS 5 answers only through the callback, and a first argument that is not a
      // function is taken as a delegate with no search region, which never answers here.
      search(callback: unknown, request: Partial<PointsOfInterestRequest> = {}) {
        if (typeof callback !== 'function') return undefined
        const answer = callback as (
          error: Error | null,
          response?: { places: MapKitPlace[] },
        ) => void
        seen.searches.push({
          center: request.center,
          radius: request.radius ?? 0,
          filter: request.pointOfInterestFilter,
        })
        void Promise.resolve(options.holdSearch?.()).then(() =>
          options.searchFails
            ? answer(new Error('Network Error'))
            : answer(null, { places: options.places ?? [] }),
        )
        return undefined
      }
    },
  }
  const listenerCount = (type: string) => listeners.get(type)?.size ?? 0
  const newest = () => {
    const map = seen.maps.at(-1) as unknown as InstanceType<typeof mapkit.Map> | undefined
    if (!map) throw new Error('no map: expected the code under test to have made one')
    return map
  }
  const moveMap = (lat: number, lon: number, { settle = true } = {}) => {
    const map = newest()
    map.dispatch('scroll-start')
    map.dispatch('region-change-start')
    map.place({ center: { latitude: lat, longitude: lon } })
    if (!settle) return
    map.dispatch('region-change-end')
    map.dispatch('scroll-end')
  }
  const zoomMap = (factor: number) => {
    const map = newest()
    map.dispatch('zoom-start')
    map.dispatch('region-change-start')
    map.place({ factor })
    map.dispatch('region-change-end')
    map.dispatch('zoom-end')
  }
  const mapListenerCount = () =>
    [...newest().listeners.values()].reduce((total, { size }) => total + size, 0)
  const tapMap = () => newest().dispatch('single-tap')
  return {
    mapkit: mapkit as unknown as MapKit,
    seen,
    dispatch,
    listenerCount,
    moveMap,
    zoomMap,
    mapListenerCount,
    tapMap,
  }
}

/** A point of interest as MapKit JS returns it. */
export function fakePlace(name: string, latitude: number, longitude: number): MapKitPlace {
  return {
    id: `id-${name}`,
    name,
    coordinate: { latitude, longitude },
    fullThoroughfare: '1 Main St',
  }
}
