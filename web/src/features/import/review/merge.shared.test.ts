import { describe, expect, test } from 'vitest'
import cases from '../../../../../fixtures/import/merge.json'
import {
  catalogEntryFrom,
  foundTuneFrom,
  type CatalogCase,
  type RowCase,
} from '../../../test/importCases'
import { mergeAdds, mergeFoundTunes } from './merge'

interface MergeCase {
  name: string
  into: string
  before: RowCase | CatalogCase
  row: RowCase
  after: RowCase | CatalogCase
}

const CASES = cases as MergeCase[]
const linksOf = (tune: RowCase | CatalogCase) => (tune.links ?? []).map((url) => ({ url }))

// The Swift client reads the same file, so both clients merge the same values.
describe('mergeAdds', () => {
  test.each(CASES.filter((c) => c.into === 'catalog'))('$name', (c) => {
    const before = catalogEntryFrom('t', c.before as CatalogCase)
    const after = catalogEntryFrom('t', c.after as CatalogCase)
    const change = mergeAdds(before, linksOf(c.before), foundTuneFrom(c.row))

    expect({ ...before.tune, ...change.tune }).toEqual(after.tune)
    expect({ ...before.userTune, ...change.userTune }).toEqual({
      ...after.userTune,
      archived_at: before.userTune.archived_at,
    })
    expect(change.restoresFromArchive).toBe(before.userTune.archived_at !== null)
    expect([...linksOf(c.before), ...change.links.map(({ url }) => ({ url }))]).toEqual(
      linksOf(c.after),
    )
  })

  test('names only what it fills', () => {
    const before = catalogEntryFrom('t', {
      title: 'Lost Girl',
      archived: false,
      key: 'A',
      tunings: { violin: { tuning: 'Cross A (AEAE)' } },
    })
    const row = foundTuneFrom({
      title: 'Lost Girl',
      key: 'A',
      genre: 'Irish',
      tunings: { violin: 'Cross G (GDGD)', guitar: 'DADGAD' },
    })
    const change = mergeAdds(before, [], row)
    expect(Object.keys(change.tune).sort()).toEqual(['genre', 'tunings'])
    expect(change.tuningInstruments).toEqual(['guitar'])
    expect(change.userTune).toEqual({})
  })
})

describe('mergeFoundTunes', () => {
  test.each(CASES.filter((c) => c.into === 'list'))('$name', (c) => {
    expect(mergeFoundTunes(foundTuneFrom(c.before as RowCase), foundTuneFrom(c.row))).toEqual(
      foundTuneFrom(c.after as RowCase),
    )
  })
})
