import { expect } from 'vitest'
import { describeSharedCases, loadSharedCases } from '../test/sharedCases'
import {
  placesOfRecordings,
  type PlacedRecording,
  type PlaceOfRecordings,
  type SavedPlaceRow,
} from './recordingPlaces'

type Input = { recordings: PlacedRecording[]; places: SavedPlaceRow[] }
type Expected = { places: PlaceOfRecordings[] }

const cases = loadSharedCases<Input, Expected>(
  import.meta.glob('../../../fixtures/recording-places/*.json', { eager: true, import: 'default' }),
  'web',
)

const near = (value: number): number => expect.closeTo(value, 6) as number

describeSharedCases('recording place shared cases', cases, 7, ({ input, expected }) => {
  expect(placesOfRecordings(input.recordings, input.places)).toEqual(
    expected.places.map((place) => ({ ...place, lat: near(place.lat), lon: near(place.lon) })),
  )
})
