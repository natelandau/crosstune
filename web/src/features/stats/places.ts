import { placesOfRecordings } from '../../domain/recordingPlaces'
import type { RecordingPlace, StatsPlace, StatsRecording } from './types'

/** The places of the given recordings with how many each holds, for the Places map. */
export function groupPlaces(
  recordings: readonly StatsRecording[],
  places: readonly StatsPlace[],
): RecordingPlace[] {
  return placesOfRecordings(recordings, places).map(({ key, name, lat, lon, recordingIds }) => ({
    key,
    name,
    lat,
    lon,
    count: recordingIds.length,
  }))
}
