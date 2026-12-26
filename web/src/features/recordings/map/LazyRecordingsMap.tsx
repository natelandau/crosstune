import { lazy, Suspense, type ComponentType } from 'react'
import { useMapKitState } from '../../../platform/useMapKit'
import { MAP_UNAVAILABLE, MapMessage } from '../../../ui/LocationMap'
import type { RecordingsMapProps } from './RecordingsMap'

const MapLoadFailed: ComponentType<RecordingsMapProps> = () => (
  <MapMessage message={MAP_UNAVAILABLE} height="100%" />
)

const Loaded = lazy(() =>
  import('./RecordingsMap').then(
    ({ RecordingsMap }) => ({ default: RecordingsMap as ComponentType<RecordingsMapProps> }),
    (error: unknown) => {
      // A tab left open across a deploy asks for a file that is gone. The list still works.
      console.warn('recordings map: could not load its code; expected its chunk to import', error)
      return { default: MapLoadFailed }
    },
  ),
)

/** The recordings map, whose code loads the first time it shows. */
export function LazyRecordingsMap(props: RecordingsMapProps) {
  // Starts loading MapKit beside the map's code, which would ask for it only once it runs.
  useMapKitState()
  return (
    <Suspense fallback={null}>
      <Loaded {...props} />
    </Suspense>
  )
}
