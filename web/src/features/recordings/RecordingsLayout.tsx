import { AudioLines } from 'lucide-react'
import { useState } from 'react'
import { useOutlet, useParams } from 'react-router'
import { destination } from '../../layout/destinations'
import { Columns } from '../../layout/Columns'
import { CHOOSE_FROM_RECORDING, DetailEmpty } from '../../layout/DetailEmpty'
import { useRecordingsView } from '../../layout/recordingsView'
import { useIsSideways } from '../../platform/frame'
import { RECORDING } from '../../text/format'
import { useConfirm } from '../../ui/Confirm'
import { EmptyState } from '../../ui/EmptyState'
import { NOTHING_MATCHES } from '../catalog/catalogCopy'
import { TUNE } from '../tune/tunePageCopy'
import { FLOATING } from './map/floating'
import { useMapPlaces } from './map/useMapPlaces'
import { MAP_VIEW } from './recordingsCopy'
import { RecordingsScreen } from './RecordingsScreen'
import { useRecordingsScreen } from './useRecordingsScreen'

const RECORDINGS = destination('recordings')

/**
 * The recordings' columns, with the map, a tune opened from a group heading, or a recording's
 * page as the detail.
 */
export function RecordingsLayout() {
  const detail = useOutlet()
  const { recordingId } = useParams()
  const [view] = useRecordingsView()
  // Read here so the list and the map show the same recordings.
  const screen = useRecordingsScreen({ confirm: useConfirm() })
  const mapPlaces = useMapPlaces(
    screen.ready && view === 'map' ? screen.listedViews : null,
    screen.sort,
  )
  const isSideways = useIsSideways()
  // Null in one column, where the list screen shows the map itself.
  const [mapColumn, setMapColumn] = useState<HTMLElement | null>(null)
  const [toolbar, setToolbar] = useState<HTMLElement | null>(null)
  // Until the recordings are read, the column stays blank rather than show another empty state.
  const isMapShown = view === 'map' && (!screen.ready || screen.total > 0)
  const pageLabel = recordingId ? RECORDING : TUNE
  return (
    <Columns
      list={
        <RecordingsScreen
          screen={screen}
          mapPlaces={mapPlaces}
          mapColumn={mapColumn}
          toolbar={toolbar}
          isPageOpen={detail !== null}
        />
      }
      listLabel={RECORDINGS.label}
      detail={detail}
      detailLabel={detail === null && isMapShown ? MAP_VIEW : pageLabel}
      empty={<DetailEmpty hint={CHOOSE_FROM_RECORDING} />}
      backdrop={{
        isShown: isMapShown,
        isBesideOnPhone: isSideways,
        content: (
          <>
            {isSideways && (
              // Before the map, so the keyboard reaches the buttons without passing every pin.
              <div
                ref={setToolbar}
                className={`absolute end-[max(0.75rem,env(safe-area-inset-right))] top-2 z-20 flex items-center gap-1 empty:hidden ${FLOATING}`}
              />
            )}
            <div ref={setMapColumn} className="size-full">
              {screen.ready && screen.listed === 0 && (
                <div className={isSideways ? 'pt-15' : undefined}>
                  <EmptyState arriving icon={AudioLines} title={NOTHING_MATCHES} />
                </div>
              )}
            </div>
          </>
        ),
      }}
    />
  )
}
