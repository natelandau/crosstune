import { describe, expect, test } from 'vitest'
import cases from '../../../../../fixtures/import/same-name.json'
import type { CatalogEntry } from '../../../db/types'
import {
  catalogEntryFrom,
  foundTuneFrom,
  type CatalogCase,
  type RowCase,
} from '../../../test/importCases'
import type { ReviewRow } from './reviewModel'
import {
  candidateId,
  currentAnswers,
  keepBothForAll,
  mergeAll,
  reviewSameNames,
  type Answer,
} from './sameName'

interface SameNameCase {
  name: string
  catalog: (CatalogCase & { id: string })[]
  rows: (RowCase & { id: string; included?: boolean })[]
  answers?: Record<string, { kind: string; with?: string } | undefined>
  mergeAll?: boolean
  expected: {
    row: string
    with: { id: string; from: string; archived: boolean }[]
    answer: { kind: string; with?: string } | null
  }[]
}

const CASES = cases as SameNameCase[]

function reviewRow(key: string, row: RowCase, included = true): ReviewRow {
  return { key, tune: foundTuneFrom(row), included, shortened: false }
}

function answersOf(c: SameNameCase): Map<string, Answer> {
  const catalogIds = new Set(c.catalog.map(({ id }) => id))
  const answers = new Map<string, Answer>()
  for (const [row, answer] of Object.entries(c.answers ?? {})) {
    const id = answer?.with
    if (id === undefined) answers.set(row, { kind: 'keepBoth' })
    else {
      const from = catalogIds.has(id) ? 'catalog' : 'list'
      answers.set(row, { kind: 'merge', with: candidateId(from, id) })
    }
  }
  return answers
}

const sallyAnns = (...keys: string[]) => keys.map((key) => reviewRow(key, { title: 'Sally Ann' }))
const sallyAnnEntry = (id: string): CatalogEntry =>
  catalogEntryFrom(id, { title: 'Sally Ann', archived: false })

describe('reviewSameNames', () => {
  // The Swift client reads the same file, so both clients ask the same questions.
  test.each(CASES)('$name', (c) => {
    const rows = c.rows.map((row) => reviewRow(row.id, row, row.included))
    const catalog = c.catalog.map((tune) => catalogEntryFrom(tune.id, tune))
    const given = answersOf(c)
    const answers = c.mergeAll ? mergeAll(rows, catalog, given) : given

    expect(reviewSameNames(rows, catalog, answers).questions).toMatchObject(
      c.expected.map((question) => {
        const candidates = question.with.map(({ id, from, archived }) => ({
          id: candidateId(from === 'catalog' ? 'catalog' : 'list', id),
          from,
          archived,
        }))
        const target = question.with.find(({ id }) => id === question.answer?.with)
        return {
          row: question.row,
          candidates,
          answer: target
            ? { kind: 'merge', with: candidates[question.with.indexOf(target)]?.id }
            : question.answer,
        }
      }),
    )
  })

  test('tells a catalog tune from a row that has the same id', () => {
    const rows = sallyAnns('1', '2')
    const merge = (from: 'catalog' | 'list') =>
      reviewSameNames(
        rows,
        [sallyAnnEntry('1')],
        new Map<string, Answer>([
          ['1', { kind: 'keepBoth' }],
          ['2', { kind: 'merge', with: candidateId(from, '1') }],
        ]),
      ).rowsToWrite.map((row) => [row.key, row.mergeInto?.userTune.id ?? null])
    expect(merge('catalog')).toEqual([
      ['1', null],
      ['2', '1'],
    ])
    expect(merge('list')).toEqual([['1', null]])
  })

  test('a row whose merge target is gone has no target', () => {
    const answers = new Map<string, Answer>([
      ['a', { kind: 'merge', with: candidateId('catalog', 'gone') }],
    ])
    expect(reviewSameNames(sallyAnns('a'), [], answers)).toMatchObject({
      questions: [],
      rowsToWrite: [{ key: 'a', mergeInto: null }],
    })
  })
})

test('Keep Both for All replaces every answer, also with several candidates', () => {
  const rows = sallyAnns('a', 'b', 'c')
  const answers = keepBothForAll(
    rows,
    [],
    new Map<string, Answer>([['b', { kind: 'merge', with: candidateId('list', 'a') }]]),
  )
  const { questions } = reviewSameNames(rows, [], answers)
  expect(questions.map(({ row, answer }) => [row, answer])).toEqual([
    ['b', { kind: 'keepBoth' }],
    ['c', { kind: 'keepBoth' }],
  ])
})

test('the rows after the merges hold the values of the rows merged into them', () => {
  const rows = [
    reviewRow('a', { title: 'Sally Ann' }),
    reviewRow('b', { title: 'Lost Girl' }),
    reviewRow('c', { title: 'Sally Ann', key: 'A' }),
    reviewRow('d', { title: 'Lost John' }, false),
  ]
  const answers = mergeAll(rows, [], new Map())
  expect(reviewSameNames(rows, [], answers).rowsToWrite).toMatchObject([
    { key: 'a', tune: { title: 'Sally Ann', key: 'A' } },
    { key: 'b' },
  ])
  expect(rows[0]?.tune.key).toBeNull()
})

test('a question that comes back is open again', () => {
  const rows = sallyAnns('a')
  const catalog = [sallyAnnEntry('t')]
  const answers = keepBothForAll(rows, catalog, new Map())
  expect(currentAnswers(reviewSameNames(rows, catalog, answers).questions)).toEqual(answers)

  const withoutQuestion = currentAnswers(reviewSameNames(rows, [], answers).questions)
  expect(reviewSameNames(rows, catalog, withoutQuestion).questions).toMatchObject([
    { row: 'a', answer: null },
  ])
})
