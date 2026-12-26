import { useLiveQuery } from 'dexie-react-hooks'
import { useEffect, useMemo, useState } from 'react'
import { useDb } from '../../../db/DbProvider'
import { placesOfRecordings, type PlaceOfRecordings } from '../../../domain/recordingPlaces'
import { setOpenPlace, useOpenPlace, type OpenPlace } from '../../../ui/openPlaceSession'
import { compareIds } from '../../../text/compareIds'
import { arrangeRecordings, type Arrangement, type SortChoice } from '../arrangeRecordings'
import { hasNoLocation } from '../recordingsFilters'
import type { RecordingView } from '../useRecordings'

export interface MapPlaces {
  places: PlaceOfRecordings[]
  /** Whether `places` has been read, so an empty one means that no place matches. */
  isRead: boolean
  /** How many listed recordings have no coordinates. */
  withoutLocation: number
  open: PlaceOfRecordings | null
  setOpen: (place: PlaceOfRecordings | null) => void
  /** The open place's recordings, grouped and sorted as the list's. */
  openArrangement: Arrangement | null
}

const NO_PLACES: PlaceOfRecordings[] = []

/**
 * The open place among `places`. Naming or moving a location changes a place's key, so a key
 * that is gone leads to the place with the most of the recordings it held, the first on a tie.
 */
function findOpenPlace(
  places: readonly PlaceOfRecordings[],
  held: OpenPlace,
): PlaceOfRecordings | null {
  const sameKey = places.find((place) => place.key === held.key)
  if (sameKey) return sameKey
  const former = new Set(held.recordingIds)
  let found: PlaceOfRecordings | null = null
  let most = 0
  for (const place of places) {
    const count = place.recordingIds.filter((id) => former.has(id)).length
    if (count > most) {
      found = place
      most = count
    }
  }
  return found
}

const holdsSame = (held: OpenPlace, place: PlaceOfRecordings) =>
  held.key === place.key &&
  held.recordingIds.length === place.recordingIds.length &&
  held.recordingIds.every((id, index) => id === place.recordingIds[index])

const setOpen = (place: PlaceOfRecordings | null) =>
  setOpenPlace(place && { key: place.key, recordingIds: place.recordingIds })

/** The last value that was not null, or null before the first one. */
function useLastKnown<T>(value: T | null): T | null {
  const [known, setKnown] = useState(value)
  if (value !== null && value !== known) setKnown(value)
  return value ?? known
}

/** The former value while `value` holds the same data, so what draws it does not draw again. */
function useSameWhileEqual<T>(value: T): T {
  const [former, setFormer] = useState(value)
  const isEqual = useMemo(
    () => former === value || JSON.stringify(former) === JSON.stringify(value),
    [former, value],
  )
  if (!isEqual) setFormer(value)
  return isEqual ? former : value
}

/**
 * The places of the listed recordings, and the one that is open, which outlasts the screen.
 *
 * @param shown What the list shows after search and filters. Null until it is read, so an open
 *   place is not closed for having no recordings yet, and while the map is not chosen, which
 *   leaves everything as it was.
 */
export function useMapPlaces(shown: readonly RecordingView[] | null, sort: SortChoice): MapPlaces {
  const db = useDb()
  const isNeeded = shown !== null
  const listed = useLastKnown(shown)
  const saved = useLastKnown(
    useLiveQuery(async () => (isNeeded ? db.places.toArray() : null), [db, isNeeded]) ?? null,
  )
  const read = useSameWhileEqual(
    useMemo(() => {
      if (!listed || !saved) return null
      // In a fixed order, so a new sort gives the same places.
      const recordings = listed.map((view) => view.recording)
      return placesOfRecordings(
        recordings.sort((a, b) => compareIds(a.id, b.id)),
        saved,
      )
    }, [listed, saved]),
  )
  const places = read ?? NO_PLACES
  const held = useOpenPlace()
  const open = useMemo(() => (held ? findOpenPlace(places, held) : null), [places, held])

  useEffect(() => {
    if (!read || !held) return
    if (!open || !holdsSame(held, open)) setOpen(open)
  }, [read, held, open])

  const openArrangement = useMemo(() => {
    if (!open || !listed) return null
    const members = new Set(open.recordingIds)
    // Search has narrowed `listed` already, so no query applies again.
    return arrangeRecordings(
      listed.filter((view) => members.has(view.recording.id)),
      sort,
      '',
    )
  }, [open, listed, sort])

  const withoutLocation = useMemo(() => listed?.filter(hasNoLocation).length ?? 0, [listed])

  return { places, isRead: read !== null, withoutLocation, open, setOpen, openArrangement }
}
