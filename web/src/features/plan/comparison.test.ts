import { expect, it } from 'vitest'
import { comparison } from './comparison'
import { INCLUDED_FEATURES } from './included'
import {
  FEATURE_RECORDINGS,
  FEATURE_SYNCED_STORAGE,
  INCLUDED_EVERY_DEVICE,
  INCLUDED_RECORD,
} from './planCopy'

it('gives a feature in both lists the same icon in each', () => {
  const compared = new Map(comparison(5).map((feature) => [feature.title, feature.icon]))
  const included = new Map(INCLUDED_FEATURES.map((feature) => [feature.title, feature.icon]))
  const overlaps = [
    [FEATURE_RECORDINGS, INCLUDED_RECORD],
    [FEATURE_SYNCED_STORAGE, INCLUDED_EVERY_DEVICE],
  ]
  // Every included feature has its comparison row.
  expect(overlaps.map(([, title]) => title).sort()).toEqual([...included.keys()].sort())
  for (const [row, feature] of overlaps) {
    expect(compared.get(row!)).toBeDefined()
    expect(compared.get(row!)).toBe(included.get(feature!))
  }
})
