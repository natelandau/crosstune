import { AnimatePresence } from 'motion/react'
import {
  useEffect,
  useLayoutEffect,
  useRef,
  useState,
  type DragEvent,
  type ReactNode,
  type RefObject,
} from 'react'
import { createPortal } from 'react-dom'
import { usePane } from '../../../layout/pane'
import { useShellBars } from '../../../layout/shellBars'
import { useStampedDensity } from '../../../platform/density'
import { useBackEntry } from '../../../ui/backEntries'
import { restoreFocusAfterDialog } from '../../../ui/dialogFocus'
import { useSubheadingLevel } from '../../../ui/headingLevel'
import type { ListSort } from '../../../ui/ListHeader'
import { focusPaneTarget, isFocusLost } from '../../../ui/paneFocus'
import { useScopeShown } from '../../../ui/ShownScope'
import { useElementSize, useShownLength } from '../../../ui/useElementSize'
import { useAnalytics } from '../../../usage/AnalyticsProvider'
import { countBucket } from '../../../usage/buckets'
import { NO_LOCATIONS_HINT, NO_LOCATIONS_TITLE } from '../recordingsCopy'
import { LazyRecordingsMap } from './LazyRecordingsMap'
import { PlacePanel } from './PlacePanel'
import type { RecordingsMapHandle } from './RecordingsMap'
import type { MapPlaces } from './useMapPlaces'

/** The gap around a place's panel, in points. */
const PANEL_GAP_PT = 8

/**
 * The strip of map at its foot that holds Apple's mark and Legal link, in points. Apple's terms
 * let nothing cover them. Safari draws them larger with the device's text size.
 */
const APPLE_MARK_STRIP_PT = 32

/** How far the map runs below the phone's screen, so Apple's mark clears the tab bar. */
const MAP_OVERHANG_PT = 4

/** How much of the map in view the low panel takes. */
const LOW_SHARE = 0.53

// React passes the map's events on to the list that renders it, whose column takes files.
const REFUSE_FILES = {
  onDragEnter: (event: DragEvent) => event.stopPropagation(),
  onDragLeave: (event: DragEvent) => event.stopPropagation(),
  onDragOver: (event: DragEvent) => {
    event.stopPropagation()
    // Left alone, the browser opens a dropped file in place of the app.
    event.preventDefault()
    event.dataTransfer.dropEffect = 'none'
  },
  onDrop: (event: DragEvent) => {
    event.stopPropagation()
    event.preventDefault()
  },
}

/**
 * The recordings map, filling `mapColumn`, or else what its own column has left, with an open
 * place's panel over its foot. Keep it mounted once shown, and hide it with `shown`, since each
 * map that starts counts toward a daily limit.
 */
export function RecordingsMapPane({
  mapColumn,
  shown,
  lacksLocations,
  withoutLocation,
  toolbar,
  onShowWithoutLocation,
  mapPlaces,
  narrowing,
  sort,
  titleRef,
  placeRef,
  placeTitleRef,
  rows,
}: {
  /** The column beside the list that the map fills, or null for one column. */
  mapColumn: HTMLElement | null
  shown: boolean
  /** Whether no recording at all has a location, which a message then says. */
  lacksLocations: boolean
  /** How many recordings that pass have no location, which the map says beside the list. */
  withoutLocation: number
  /** The screen's buttons over the map's top corner, or null where they are elsewhere. */
  toolbar: HTMLElement | null
  onShowWithoutLocation: () => void
  mapPlaces: MapPlaces
  /** The search and filters behind the places, as text. */
  narrowing: string
  /** The sort control for a place's header, where it has one. */
  sort?: ListSort
  /** The screen's title, which takes focus when a place closes and its pin is gone. */
  titleRef: RefObject<HTMLElement | null>
  /** On the open place, which the list draws where the map is beside it. */
  placeRef: RefObject<HTMLElement | null>
  placeTitleRef: RefObject<HTMLHeadingElement | null>
  /** The open place's recordings, for its panel. */
  rows: ReactNode
}) {
  const { places, open, setOpen } = mapPlaces
  const analytics = useAnalytics()
  const touch = useStampedDensity() === 'touch'
  const inView = useScopeShown() && shown
  const map = useRef<RecordingsMapHandle>(null)
  const isBeside = mapColumn !== null
  const panelScroller = useRef<HTMLDivElement>(null)
  const listScroller = usePane()?.scroller
  const scroller = isBeside ? listScroller : panelScroller
  // The map draws into one node that moves between the columns, so a resize never starts another.
  const [host] = useState(() => {
    const element = document.createElement('div')
    element.className = 'contents'
    return element
  })
  const ownColumn = useRef<HTMLDivElement>(null)
  useLayoutEffect(() => {
    ;(mapColumn ?? ownColumn.current)?.append(host)
  }, [mapColumn, host])
  const space = useRef<HTMLDivElement>(null)
  const clearSpace = useRef<HTMLDivElement>(null)
  const height = useShownLength(useElementSize(space).height)
  const clearHeight = useShownLength(useElementSize(clearSpace).height)
  // On the phone the tab bar floats above the strip already.
  const covered = height - clearHeight
  const panelBottom = PANEL_GAP_PT + Math.max(0, APPLE_MARK_STRIP_PT - covered)
  const tall = Math.max(0, clearHeight - PANEL_GAP_PT - panelBottom)
  const low = Math.min(tall, Math.round(clearHeight * LOW_SHARE))
  // The selection bar leaves no gap under a floating player for the mark, so the map ends above it.
  const endsAboveBars = useShellBars() === 'selection'
  const overhang = endsAboveBars ? -covered : Math.min(covered, MAP_OVERHANG_PT)

  const close = () => setOpen(null)
  useBackEntry({ layer: 'screen', back: close }, inView && open !== null)

  const [openings, setOpenings] = useState(0)
  const focusesHeader = useRef(false)
  const onOpen = (key: string | null) => {
    const place = places.find((one) => one.key === key) ?? null
    if (place && place.key === open?.key) {
      if (placeTitleRef.current) focusPaneTarget(placeTitleRef.current)
      return
    }
    if (place) {
      focusesHeader.current = true
      setOpenings((count) => count + 1)
      analytics.send('recordings_place_opened', {
        recordings_count: countBucket(place.recordingIds.length),
      })
    }
    setOpen(place)
  }
  useEffect(() => {
    if (!focusesHeader.current) return
    focusesHeader.current = false
    if (!open || !placeTitleRef.current) return
    scroller?.current?.scrollTo(0, 0)
    focusPaneTarget(placeTitleRef.current)
  }, [open, placeTitleRef, scroller])

  const openKey = open?.key ?? null
  const formerKey = useRef(openKey)
  useEffect(() => {
    const former = formerKey.current
    formerKey.current = openKey
    if (former === null || openKey !== null) return
    if (!inView) {
      // Beside the list, a place can also close while a page is over the map and its pins.
      if (isBeside && isFocusLost() && titleRef.current) focusPaneTarget(titleRef.current)
      return
    }
    const focusPin = () => {
      if (!map.current?.focusPin(former) && titleRef.current) focusPaneTarget(titleRef.current)
    }
    // Focus the musician has put elsewhere, such as in the search field, stays there.
    if (isFocusLost() || placeRef.current?.contains(document.activeElement)) focusPin()
    else restoreFocusAfterDialog(focusPin)
  }, [openKey, inView, isBeside, titleRef, placeRef])

  const Heading = `h${useSubheadingLevel()}` as const
  const pane = (
    <div
      ref={space}
      hidden={!shown}
      {...(isBeside ? REFUSE_FILES : {})}
      className={`relative overflow-hidden ${isBeside ? 'size-full' : 'isolate -mb-(--float-clearance) min-h-80 flex-1'}`}
    >
      <div
        inert={lacksLocations}
        // The map's controls stay under a place's panel. Beside the list there is no panel, and
        // they must stack over the reach of the handle between the columns instead.
        className={`absolute inset-0 ${isBeside ? '' : 'isolate'} ${lacksLocations ? 'opacity-50' : ''}`}
        style={{ bottom: -overhang }}
      >
        <LazyRecordingsMap
          ref={map}
          places={places}
          narrowing={narrowing}
          openKey={openKey}
          onOpen={onOpen}
          withoutLocation={isBeside ? withoutLocation : 0}
          toolbar={toolbar}
          onShowWithoutLocation={onShowWithoutLocation}
          controls={touch ? 'touch' : 'pointer'}
          inset={covered + overhang + (open && !isBeside ? low + panelBottom : 0)}
        />
      </div>
      {lacksLocations && (
        <div
          className={`absolute inset-0 flex items-center justify-center p-6 ${toolbar ? 'pt-15 pb-(--float-clearance)' : ''}`}
        >
          <div className="bg-page rounded-(--radius) px-8 py-6 text-center shadow-(--shadow-float)">
            <Heading className="t-heading">{NO_LOCATIONS_TITLE}</Heading>
            <p className="t-secondary text-secondary max-w-xs pt-1">{NO_LOCATIONS_HINT}</p>
          </div>
        </div>
      )}
      <div
        ref={clearSpace}
        className="pointer-events-none absolute inset-x-0 top-0 bottom-(--float-clearance) *:pointer-events-auto"
      >
        {!isBeside && (
          <AnimatePresence initial={false}>
            {open && tall > 0 && (
              <PlacePanel
                key="place"
                ref={placeRef}
                titleRef={placeTitleRef}
                rowsRef={panelScroller}
                place={open}
                openings={openings}
                heights={{ low, tall }}
                bottom={panelBottom}
                sort={sort}
                onClose={close}
              >
                {rows}
              </PlacePanel>
            )}
          </AnimatePresence>
        )}
      </div>
    </div>
  )
  return (
    <>
      <div ref={ownColumn} className="contents" />
      {createPortal(pane, host)}
    </>
  )
}
