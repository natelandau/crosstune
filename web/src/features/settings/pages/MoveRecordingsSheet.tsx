import { Sheet } from '../../../ui/Sheet'
import { LocationList, LocationRow } from '../../recordings/LocationRows'
import { chooseLocationHelp, moveRecordingsTitle } from '../settingsCopy'
import type { SavedLocationRow } from '../useSavedLocations'

/** Picks the saved location that another one's recordings move to. */
export function MoveRecordingsSheet({
  recordings,
  locations,
  isOpen,
  onOpenChange,
  onPick,
  onClosed,
}: {
  /** How many recordings move. */
  recordings: number
  /** The locations offered. */
  locations: readonly SavedLocationRow[]
  isOpen: boolean
  onOpenChange: (open: boolean) => void
  onPick: (location: SavedLocationRow) => void
  onClosed: () => void
}) {
  return (
    <Sheet
      isOpen={isOpen}
      onOpenChange={onOpenChange}
      onClosed={onClosed}
      title={moveRecordingsTitle(recordings)}
      height="part"
    >
      <div className="pb-4">
        <p className="t-secondary text-secondary px-4">{chooseLocationHelp(recordings)}</p>
        <LocationList label={moveRecordingsTitle(recordings)}>
          {locations.map((location) => (
            <LocationRow
              key={location.place.id}
              id={location.place.id}
              name={location.place.name}
              detail={location.place.address}
              onPress={() => onPick(location)}
            />
          ))}
        </LocationList>
      </div>
    </Sheet>
  )
}
