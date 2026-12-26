import { expect, it } from 'vitest'
import { describeSharedCases, loadSharedCases } from '../test/sharedCases'
import { groupPins, pinLevel, splitLevel, type PinGroup, type PinInput } from './pinGroups'

type Input = { places: PinInput[]; level: number }
type Expected = { groups: PinGroup[]; split_level?: number }

const cases = loadSharedCases<Input, Expected>(
  import.meta.glob('../../../fixtures/pin-groups/*.json', { eager: true, import: 'default' }),
  'web',
)

const near = (value: number): number => expect.closeTo(value, 6) as number

describeSharedCases('pin group shared cases', cases, 13, ({ input, expected }) => {
  expect(groupPins(input.places, input.level)).toEqual(
    expected.groups.map((group) => ({
      members: group.members,
      count: group.count,
      lat: near(group.lat),
      lon: near(group.lon),
      offset: { x: near(group.offset.x), y: near(group.offset.y) },
    })),
  )
  if (expected.split_level !== undefined) {
    expect(splitLevel(input.places)).toBe(expected.split_level)
  }
})

it.each([
  [262_144, 10],
  [360_000, 10],
  [380_000, 10.5],
  [100, 0],
  [1e12, 19],
])('a world %d points wide is at level %d', (worldWidthPt, level) => {
  expect(pinLevel(worldWidthPt)).toBe(level)
})
