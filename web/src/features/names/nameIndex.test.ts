import { describe, expect, it } from 'vitest'
import { recordingRow, tuneRow, userTuneRow } from '../../test/rows'
import { allNames, matchNames, nameIndex, recentNames } from './nameIndex'

const empty = { recordings: [], tunes: [], userTunes: [] }

function playedBy(id: string, names: string[], updatedAt = '2026-01-01T00:00:00.000Z') {
  return recordingRow(id, { player_names: names, updated_at: updatedAt })
}

describe('matchNames', () => {
  const index = nameIndex({
    ...empty,
    recordings: [playedBy('r1', ['Sam Tomlin', 'Tommy Jarrell', 'Bruce'])],
  })

  it.each([
    { case: 'one word', query: 'jar' },
    { case: 'words running on', query: 'tommy jar' },
  ])('finds a name by the start of any word, from $case', ({ query }) => {
    expect(matchNames(index, query, []).map((use) => use.name)).toEqual(['Tommy Jarrell'])
  })

  it('lists names that start with the query before names with a later word match', () => {
    expect(matchNames(index, 'tom', []).map((use) => use.name)).toEqual([
      'Tommy Jarrell',
      'Sam Tomlin',
    ])
  })

  it('never returns an excluded name, whatever its case', () => {
    expect(matchNames(index, 'tom', ['TOMMY JARRELL']).map((use) => use.name)).toEqual([
      'Sam Tomlin',
    ])
  })
})

describe('nameIndex', () => {
  it('counts only rows that are not deleted', () => {
    const index = nameIndex({
      ...empty,
      recordings: [
        playedBy('r1', ['Ada']),
        recordingRow('r2', { player_names: ['Ada'], deleted_at: '2026-02-01T00:00:00.000Z' }),
      ],
    })
    expect(index).toEqual([
      { name: 'Ada', recordings: 1, tunes: 0, lastUsedAt: '2026-01-01T00:00:00.000Z' },
    ])
  })

  it('counts a tune once when a name is its composer and its learned-from', () => {
    const index = nameIndex({
      ...empty,
      tunes: [tuneRow('t1', 'Reel', { composer_names: ['Ada'] })],
      userTunes: [userTuneRow('u1', 't1', { learned_from_names: ['ada'] })],
    })
    expect(index.map(({ recordings, tunes }) => ({ recordings, tunes }))).toEqual([
      { recordings: 0, tunes: 1 },
    ])
  })

  it('merges spellings that fold the same and keeps the newest use', () => {
    const index = nameIndex({
      ...empty,
      recordings: [
        playedBy('r1', ['Bruce Molsky'], '2026-03-01T00:00:00.000Z'),
        playedBy('r2', ['bruce molsky'], '2026-05-01T00:00:00.000Z'),
        playedBy('r3', ['Bruce Molsky'], '2026-04-01T00:00:00.000Z'),
      ],
    })
    expect(index).toEqual([
      {
        name: 'Bruce Molsky',
        recordings: 3,
        tunes: 0,
        lastUsedAt: '2026-05-01T00:00:00.000Z',
      },
    ])
  })
})

describe('recentNames', () => {
  const recordings = ['A', 'B', 'C', 'D', 'E', 'F', 'G'].map((name, i) =>
    playedBy(`r${i}`, [name], `2026-01-0${i + 1}T00:00:00.000Z`),
  )
  const index = nameIndex({ ...empty, recordings })

  it('returns the five newest names', () => {
    expect(recentNames(index, []).map((use) => use.name)).toEqual(['G', 'F', 'E', 'D', 'C'])
  })

  it('skips excluded names without shortening the list', () => {
    expect(recentNames(index, ['g']).map((use) => use.name)).toEqual(['F', 'E', 'D', 'C', 'B'])
  })
})

describe('allNames', () => {
  it('lists A to Z without excluded names', () => {
    const index = nameIndex({ ...empty, recordings: [playedBy('r1', ['Zed', 'Ada', 'Bo'])] })
    expect(allNames(index, ['bo']).map((use) => use.name)).toEqual(['Ada', 'Zed'])
  })
})
