import { expect, it } from 'vitest'
import { groupPins, pinLevel, type PinInput } from '../../../domain/pinGroups'
import {
  areaOfFrame,
  frameAll,
  frameGroup,
  frameOfRegion,
  frameToShow,
  isInView,
  type MapSpace,
} from './mapFraming'

const PHONE: MapSpace = { width: 390, height: 640, inset: 0, controls: [] }

const pin = (lat: number, lon: number, count = 1) => ({
  key: `${lat},${lon}`,
  lat,
  lon,
  count,
  offset: { x: 0, y: 0 },
})
const input = (key: string, lat: number, lon: number, count = 1): PinInput => ({
  key,
  lat,
  lon,
  count,
})

// The widest zoom of a map this tall shows 137 degrees of longitude.
it.each([
  ['146 degrees apart', pin(40.71, -74, 30), pin(35.68, 139.69, 12)],
  ['180 degrees apart', pin(0, 170, 12), pin(0, -10, 30)],
])('opens on the largest place when the widest zoom cannot show both: %s', (_name, a, b) => {
  const [largest, other] = a.count > b.count ? [a, b] : [b, a]
  for (const places of [
    [a, b],
    [b, a],
  ]) {
    const frame = frameAll(places, PHONE)
    expect(frameToShow(largest, frame, PHONE)).toBeNull()
    expect(isInView(other, frame, PHONE)).toBe(false)
  }
})

it('takes the short way between places on both sides of longitude 180', () => {
  const area = areaOfFrame(frameAll([pin(0, 179), pin(0, -179)], PHONE), PHONE)
  expect(area.longitudeDelta).toBeLessThan(10)
})

it.each([
  ['places a street apart', [input('a', 40.68, -74), input('b', 40.6803, -74)]],
  ['places far apart', [input('a', 40.68, -74), input('b', 41.9, -87.6)]],
  ['places at one point', [input('a', 40.68, -74), input('b', 40.68, -74)]],
])('splits a pressed group of %s', (_name, members) => {
  const level = pinLevel(frameGroup(members, PHONE).worldWidthPt)
  expect(groupPins(members, level).length).toBeGreaterThan(1)
})

it('reads a map as wide as the world, whose span MapKit gives as 0', () => {
  const region = {
    center: { latitude: 0, longitude: 0 },
    span: { latitudeDelta: 170, longitudeDelta: 0 },
  }
  expect(frameOfRegion(region, PHONE).worldWidthPt).toBe(PHONE.width)
})

it('moves for an open pin only when the panel covers it', () => {
  const frame = frameAll([pin(40.68, -74)], PHONE)
  expect(frameToShow(pin(40.68, -74), frame, PHONE)).toBeNull()
  expect(frameToShow(pin(40.68, -74), frame, { ...PHONE, inset: 400 })).not.toBeNull()
})
