import { PIN_JOIN_PT, type PinGroup } from '../../../domain/pinGroups'
import type { PlaceOfRecordings } from '../../../domain/recordingPlaces'
import type { MapKit, MapKitMap } from '../../../platform/mapkit'
import { centeredAnchor } from '../../../ui/mapRegion'
import { placeName, placesHeadline, rankedRowLabel } from '../../stats/copy'
import { NAME_GAP_PT, pinsWithNameRoom } from './mapFraming'
import { countRecordings, formatCount } from '../../../text/format'

/** A circle's width, in points, for one recording and for the most that still widens it. */
const CIRCLE_MIN_PT = 28
const CIRCLE_MAX_PT = 36
const COUNT_AT_MAX = 100

/** How far a pointer can move between press and release, in points, and still press a pin. */
const PRESS_SLOP_PT = 10

const FACE =
  't-caption t-num absolute top-1/2 left-1/2 flex -translate-x-1/2 -translate-y-1/2 items-center justify-center rounded-full border-2 font-semibold'
const SOLID_FACE =
  'bg-accent-fill text-on-accent-fill border-on-accent-fill shadow-(--shadow-control)'
const GROUP_FACE = `${SOLID_FACE} ring-tint-strongest ring-4`
const APPROXIMATE_FACE = 'bg-on-accent-fill text-accent-fill border-accent-fill border-dashed'
// A second ring around the edge marks the open pin apart from its color.
const OPEN_FACE =
  'bg-inverse-surface text-on-inverse-surface border-on-inverse-surface ring-inverse-surface ring-2'

// The halo keeps a name legible over whatever the map draws under it.
const NAME =
  't-caption text-primary absolute left-1/2 w-max max-w-32 -translate-x-1/2 text-center font-semibold break-words [text-shadow:0_0_2px_var(--page-background),0_0_2px_var(--page-background),0_0_4px_var(--page-background)]'

/** A pin on the map: the button that MapKit places, and what it stands for. */
interface MapPin {
  group: PinGroup
  /** The one place the pin stands for, or null for a group. */
  place: PlaceOfRecordings | null
  button: HTMLButtonElement
  face: HTMLElement
  annotation: unknown
}

/**
 * A circle's width by its recordings, by area. It depends on the count alone, so neither a zoom
 * nor a filter changes a place's pin.
 */
function circleSize(count: number): number {
  const share = (Math.sqrt(Math.min(count, COUNT_AT_MAX)) - 1) / (Math.sqrt(COUNT_AT_MAX) - 1)
  return Math.round(CIRCLE_MIN_PT + (CIRCLE_MAX_PT - CIRCLE_MIN_PT) * share)
}

/** A pin that stands for several places, as assistive technology names it. */
const groupLabel = ({ members, count }: PinGroup) =>
  rankedRowLabel(placesHeadline(members.length), countRecordings(count))

/** Whether a click ended a drag of the map that began on the pin. */
function watchForDrag(button: HTMLElement): (click: MouseEvent) => boolean {
  let from: { x: number; y: number } | null = null
  button.addEventListener('pointerdown', ({ clientX, clientY }) => {
    from = { x: clientX, y: clientY }
  })
  return (click) => {
    const start = from
    from = null
    // A click with no detail comes from a key or a screen reader.
    if (!start || click.detail === 0) return false
    return Math.hypot(click.clientX - start.x, click.clientY - start.y) > PRESS_SLOP_PT
  }
}

function drawFace(face: HTMLElement, place: PlaceOfRecordings | null, isOpen: boolean): void {
  const look = !place ? GROUP_FACE : place.isApproximate ? APPROXIMATE_FACE : SOLID_FACE
  const open = place?.isApproximate ? `${OPEN_FACE} border-dashed` : OPEN_FACE
  face.className = `${FACE} ${isOpen ? open : look}`
}

/** The pin's button, as wide as the touch target whatever its circle's width. */
function buildPin(group: PinGroup, place: PlaceOfRecordings | null): Omit<MapPin, 'annotation'> {
  const button = document.createElement('button')
  button.type = 'button'
  button.className = 'relative block cursor-default rounded-full'
  Object.assign(button.style, { width: `${PIN_JOIN_PT}px`, height: `${PIN_JOIN_PT}px` })
  button.setAttribute(
    'aria-label',
    place ? rankedRowLabel(placeName(place), countRecordings(group.count)) : groupLabel(group),
  )
  const size = circleSize(group.count)
  const face = document.createElement('span')
  Object.assign(face.style, { width: `${size}px`, height: `${size}px` })
  const count = document.createElement('span')
  count.textContent = formatCount(group.count)
  // The circle keeps its width as the text size grows, so a long count stops growing at its edge.
  count.style.fontSize = `min(1em, ${((size - 6) / (count.textContent.length * 0.62)).toFixed(1)}px)`
  face.append(count)
  button.append(face)
  return { group, place, button, face }
}

function buildName(place: PlaceOfRecordings, top: number): HTMLElement {
  const name = document.createElement('span')
  name.className = NAME
  name.style.top = `${top}px`
  name.textContent = placeName(place)
  return name
}

/** Puts each name under its pin where there is room for it. */
function placeNames(pins: readonly Omit<MapPin, 'annotation'>[], level: number, host: HTMLElement) {
  const names = pins.map(({ group, place }) =>
    place ? buildName(place, (PIN_JOIN_PT + circleSize(group.count)) / 2 + NAME_GAP_PT) : null,
  )
  // Measured together in one hidden box, so the browser lays the page out once.
  const ruler = document.createElement('div')
  ruler.className = 'pointer-events-none invisible absolute inset-0 overflow-hidden'
  ruler.append(...names.filter((name) => name !== null))
  host.append(ruler)
  const withRoom = pinsWithNameRoom(
    pins.map(({ group }, index) => {
      const name = names[index]
      return {
        pin: group,
        size: circleSize(group.count),
        name: name ? { width: name.offsetWidth, height: name.offsetHeight } : null,
      }
    }),
    level,
  )
  ruler.remove()
  names.forEach((name, index) => {
    if (name && withRoom.has(index)) pins[index]!.button.append(name)
  })
}

export interface PinHandlers {
  onPress: (group: PinGroup) => void
  /** The keyboard has moved to a pin, which can be outside the view. */
  onKeyboardFocus: (group: PinGroup) => void
}

/** The pins on one map. */
export class MapPins {
  private pins: MapPin[] = []
  private openKey: string | null = null
  /** True while code puts focus back on a pin, which the keyboard did not ask for. */
  private isRestoringFocus = false
  /** The place whose pin gets focus once it is on the page, or null. */
  private awaitedKey: string | null = null
  /** Stops waiting for a pin to focus. */
  private stopWaiting = () => {}

  constructor(
    private readonly mapkit: MapKit,
    private readonly map: MapKitMap,
    /** The element the map is in. */
    private readonly host: HTMLElement,
    private readonly handlers: PinHandlers,
  ) {}

  /**
   * Replaces every pin with one for each of `groups`, in their order, which is the order that
   * the keyboard and a screen reader follow. Focus on a pin moves to the one that holds its
   * first place now.
   */
  draw(groups: readonly PinGroup[], places: readonly PlaceOfRecordings[], level: number): void {
    const byKey = new Map(places.map((place) => [place.key, place]))
    const built = groups.map((group) =>
      buildPin(group, group.members.length === 1 ? byKey.get(group.members[0]!)! : null),
    )
    placeNames(built, level, this.host)
    const focused = this.pins.find(({ button }) => button === document.activeElement)
    const former = focused?.group.members[0] ?? this.awaitedKey
    this.clear()
    for (const pin of built) {
      const { group, button } = pin
      const endedDrag = watchForDrag(button)
      button.addEventListener('click', (click) => {
        if (!endedDrag(click)) this.handlers.onPress(group)
      })
      button.addEventListener('focus', () => {
        if (!this.isRestoringFocus && button.matches(':focus-visible'))
          this.handlers.onKeyboardFocus(group)
      })
      const annotation = new this.mapkit.Annotation(
        new this.mapkit.Coordinate(group.lat, group.lon),
        () => button,
        {
          anchorOffset: centeredAnchor(PIN_JOIN_PT, group.offset),
          calloutEnabled: false,
        },
      )
      this.map.addAnnotation(annotation)
      this.pins.push({ ...pin, annotation })
    }
    this.markOpen(this.openKey)
    if (former !== null) this.restoreFocus(former)
  }

  /** Shows the pin that stands for the place `key`, alone or in a group, as open, and no other. */
  markOpen(key: string | null): void {
    this.openKey = key
    for (const { group, place, button, face } of this.pins) {
      const isOpen = key !== null && group.members.includes(key)
      drawFace(face, place, isOpen)
      // A press on a group zooms, so it is no toggle until it holds the open place.
      if (place || isOpen) button.setAttribute('aria-pressed', String(isOpen))
      else button.removeAttribute('aria-pressed')
    }
  }

  /** Focuses the pin that stands for the place now. False when no pin does. */
  focusPin(key: string): boolean {
    if (!this.find(key)) return false
    this.restoreFocus(key)
    return true
  }

  clear(): void {
    this.stopWaiting()
    for (const { annotation } of this.pins) this.map.removeAnnotation(annotation)
    this.pins = []
  }

  /**
   * Focuses the pin that holds the place `key`, leaving the map where it is. MapKit measures a
   * new pin and puts it on the map only later, so this tries again until the pin takes focus, or
   * the musician presses or focuses something else.
   */
  private restoreFocus(key: string): void {
    const button = this.find(key)?.button
    if (!button) return
    const takesFocus = () => {
      this.isRestoringFocus = true
      button.focus({ preventScroll: true })
      this.isRestoringFocus = false
      return document.activeElement === button
    }
    if (takesFocus()) return
    const observer = new MutationObserver(() => {
      if (document.activeElement !== document.body || takesFocus()) this.stopWaiting()
    })
    const giveUp = () => this.stopWaiting()
    this.awaitedKey = key
    this.stopWaiting = () => {
      observer.disconnect()
      document.removeEventListener('pointerdown', giveUp, true)
      this.awaitedKey = null
      this.stopWaiting = () => {}
    }
    observer.observe(this.host, { childList: true, subtree: true })
    document.addEventListener('pointerdown', giveUp, true)
  }

  private find(key: string): MapPin | undefined {
    return this.pins.find(({ group }) => group.members.includes(key))
  }
}
