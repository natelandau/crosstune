import { INSTRUMENTS } from '../../../api/vocabulary'
import { rowKey, type CatalogEntry } from '../../../db/types'
import { foldText } from '../../../text/fold'
import type { FoundTune } from '../foundTune'
import { mergeFoundTunes } from './merge'
import { cutTitle, isEmptyValue, type ReviewRow } from './reviewModel'

/** The person's answer to whether a row is the same tune as another. */
export type Answer = { kind: 'merge'; with: string } | { kind: 'keepBoth' }

/** The answers so far, by the key of the row. */
export type Answers = ReadonlyMap<string, Answer>

/** A tune that a row can merge into. `id` is what an answer names in `with`. */
export type Candidate =
  | { id: string; from: 'catalog'; archived: boolean; tune: CatalogEntry }
  | { id: string; from: 'list'; archived: false; tune: ReviewRow }

/** A row that has the same name as other tunes. */
export interface Question {
  /** The key of the row that asks. */
  row: string
  candidates: Candidate[]
  /** Null while there is no answer, or when the answer names a tune that is not a candidate. */
  answer: Answer | null
}

/**
 * Name a candidate for an answer: a catalog tune by the id of its user tune, a row by its key.
 * The source is part of the name, so a tune and a row never share one.
 */
export function candidateId(from: Candidate['from'], id: string): string {
  return rowKey(from, id)
}

function foldedNames(titles: readonly string[]): Set<string> {
  const names = new Set(titles.map((title) => foldText(cutTitle(title))))
  names.delete('')
  return names
}

/** The details that tell two rows apart, in a fixed order, null for each one with no value. */
type Details = readonly (string | null)[]

function detailsOf(tune: FoundTune): Details {
  const folded = (text: string | null | undefined) =>
    text === null || text === undefined || isEmptyValue(text) ? null : foldText(text)
  return [
    isEmptyValue(tune.key) ? null : tune.key,
    isEmptyValue(tune.modes) ? null : tune.modes.join(),
    folded(tune.looseTuning),
    folded(tune.tuneType),
    ...INSTRUMENTS.map((instrument) => folded(tune.tunings[instrument])),
  ]
}

function toldApart(a: Details, b: Details): boolean {
  return a.some((value, index) => {
    const other = b[index] ?? null
    return value !== null && other !== null && value !== other
  })
}

/** A tune that later rows are compared with. */
interface Target {
  /** Its place among the candidates: the catalog first, then the tunes to add. */
  order: number
  candidate: Candidate
  /** Null for a catalog tune, which no detail tells apart from a row. */
  details: Details | null
}

/** Finds the tunes that have a name, so no row is compared with the whole catalog. */
class TargetsByName {
  private readonly targets = new Map<string, Set<Target>>()

  add(target: Target, names: Iterable<string>): void {
    for (const name of names) {
      const named = this.targets.get(name)
      if (named) named.add(target)
      else this.targets.set(name, new Set([target]))
    }
  }

  /** Every target with one of the names that the details do not tell apart, in order. */
  matching(names: Iterable<string>, details: Details): Target[] {
    const found = new Set<Target>()
    for (const name of names) {
      for (const target of this.targets.get(name) ?? []) {
        if (target.details === null || !toldApart(target.details, details)) found.add(target)
      }
    }
    return [...found].sort((a, b) => a.order - b.order)
  }
}

type ChooseAnswer = (row: string, candidates: readonly Candidate[]) => Answer | null

interface ReviewedNames {
  questions: Question[]
  /** The included rows, without the ones merged into an earlier row, whose tune has their values. */
  rows: ReviewRow[]
}

/**
 * Compare every included row with the catalog and with the rows before it, using each answer
 * before the next row is read. `fixtures/import/README.md` holds the rules for every client.
 */
function reviewNames(
  rows: readonly ReviewRow[],
  catalog: readonly CatalogEntry[],
  chooseAnswer: ChooseAnswer,
): ReviewedNames {
  const targets = new TargetsByName()
  catalog.forEach((entry, order) => {
    const candidate: Candidate = {
      id: candidateId('catalog', entry.userTune.id),
      from: 'catalog',
      archived: Boolean(entry.userTune.archived_at),
      tune: entry,
    }
    const names = foldedNames([entry.tune.title, ...entry.tune.alternate_titles])
    targets.add({ order, candidate, details: null }, names)
  })

  const questions: Question[] = []
  // By key, so a row that another merges into is replaced in its own place.
  const keptRows = new Map<string, ReviewRow>()
  const listCandidate = (row: ReviewRow): Candidate => ({
    id: candidateId('list', row.key),
    from: 'list',
    archived: false,
    tune: row,
  })

  rows.forEach((row, index) => {
    if (!row.included) return
    const names = foldedNames([row.tune.title, ...row.tune.alternateTitles])
    const details = detailsOf(row.tune)
    const matches = targets.matching(names, details)
    const candidates = matches.map(({ candidate }) => candidate)

    let mergeTarget: Target | undefined
    if (candidates.length > 0) {
      const chosen = chooseAnswer(row.key, candidates)
      if (chosen?.kind === 'merge') {
        mergeTarget = matches.find(({ candidate }) => candidate.id === chosen.with)
      }
      const answer = chosen?.kind === 'merge' && !mergeTarget ? null : chosen
      questions.push({ row: row.key, candidates, answer })
    }

    if (mergeTarget?.candidate.from === 'list') {
      const earlier = mergeTarget.candidate.tune
      const merged = { ...earlier, tune: mergeFoundTunes(earlier.tune, row.tune) }
      keptRows.set(merged.key, merged)
      mergeTarget.candidate = listCandidate(merged)
      mergeTarget.details = detailsOf(merged.tune)
    } else {
      keptRows.set(row.key, row)
    }
    targets.add(
      mergeTarget ?? { order: catalog.length + index, candidate: listCandidate(row), details },
      names,
    )
  })

  return { questions, rows: [...keptRows.values()] }
}

const givenAnswer =
  (answers: Answers): ChooseAnswer =>
  (row) =>
    answers.get(row) ?? null

/**
 * Ask about each included row that has the same name as a catalog tune or an earlier row. A
 * title never identifies a tune, so nothing merges without an answer. Call it again after an
 * edit, an answer, or a change to the catalog. Give it the rows as they were found, before their
 * tunings are settled.
 */
export function sameNameQuestions(
  rows: readonly ReviewRow[],
  catalog: readonly CatalogEntry[],
  answers: Answers,
): Question[] {
  return reviewNames(rows, catalog, givenAnswer(answers)).questions
}

/**
 * The rows that Add writes: the included ones, in order, without each row merged into an earlier
 * one, whose tune then holds its values. A row that merges into a catalog tune stays, because
 * the write reads that tune as it is then.
 */
export function rowsAfterMerges(
  rows: readonly ReviewRow[],
  catalog: readonly CatalogEntry[],
  answers: Answers,
): ReviewRow[] {
  return reviewNames(rows, catalog, givenAnswer(answers)).rows
}

function withAnswers(answers: Answers, questions: readonly Question[]): Map<string, Answer> {
  const next = new Map(answers)
  for (const { row, answer } of questions) if (answer) next.set(row, answer)
  return next
}

/**
 * Answer every question that has one candidate with a merge into it, in place of the answer it
 * had. A question with several candidates keeps its answer, or stays open.
 */
export function mergeAll(
  rows: readonly ReviewRow[],
  catalog: readonly CatalogEntry[],
  answers: Answers,
): Map<string, Answer> {
  const { questions } = reviewNames(rows, catalog, (row, candidates) => {
    const [only, second] = candidates
    return only && !second ? { kind: 'merge', with: only.id } : (answers.get(row) ?? null)
  })
  return withAnswers(answers, questions)
}

/** Answer every question with Keep Both, in place of the answer it had. */
export function keepBothForAll(
  rows: readonly ReviewRow[],
  catalog: readonly CatalogEntry[],
  answers: Answers,
): Map<string, Answer> {
  return withAnswers(answers, reviewNames(rows, catalog, () => ({ kind: 'keepBoth' })).questions)
}
