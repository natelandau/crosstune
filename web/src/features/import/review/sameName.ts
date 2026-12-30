import { INSTRUMENTS } from '../../../api/vocabulary'
import { rowKey, type CatalogEntry } from '../../../db/types'
import { foldText } from '../../../text/fold'
import type { FoundTune } from '../foundTune'
import { mergeFoundTunes } from './merge'
import { cutTitle, isEmptyValue, type ReviewRow, type RowToWrite } from './reviewModel'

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

/** Make the test for whether one of `tunes` has one of the titles, as the questions compare. */
export function sameNameTest(
  tunes: readonly CatalogEntry['tune'][],
): (titles: readonly string[]) => boolean {
  const known = foldedNames(tunes.flatMap((tune) => [tune.title, ...tune.alternate_titles]))
  return (titles) => [...foldedNames(titles)].some((name) => known.has(name))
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

  /**
   * Every target with one of the names that the details do not tell apart, in order. `chosen`
   * is one of them whatever its name.
   */
  matching(names: Iterable<string>, details: Details, chosen: Target | undefined): Target[] {
    const found = new Set<Target>(chosen ? [chosen] : [])
    for (const name of names) {
      for (const target of this.targets.get(name) ?? []) {
        if (target.details === null || !toldApart(target.details, details)) found.add(target)
      }
    }
    return [...found].sort((a, b) => a.order - b.order)
  }
}

interface NamedTarget {
  target: Target
  names: ReadonlySet<string>
}

/** The targets of a catalog by the id that an answer names, in catalog order. */
type CatalogTargets = ReadonlyMap<string, NamedTarget>

const catalogTargets = new WeakMap<readonly CatalogEntry[], CatalogTargets>()

/** Fold the names of a catalog once, as every change to the review compares with all of them. */
function targetsOfCatalog(catalog: readonly CatalogEntry[]): CatalogTargets {
  const known = catalogTargets.get(catalog)
  if (known) return known
  const targets = new Map<string, NamedTarget>()
  catalog.forEach((entry, order) => {
    const id = candidateId('catalog', entry.userTune.id)
    const candidate: Candidate = {
      id,
      from: 'catalog',
      archived: Boolean(entry.userTune.archived_at),
      tune: entry,
    }
    targets.set(id, {
      target: { order, candidate, details: null },
      names: foldedNames([entry.tune.title, ...entry.tune.alternate_titles]),
    })
  })
  catalogTargets.set(catalog, targets)
  return targets
}

type ChooseAnswer = (row: string, candidates: readonly Candidate[]) => Answer | null

export interface SameNameReview {
  questions: Question[]
  /**
   * The included rows in order, without each row merged into an earlier one, whose tune then
   * holds its values. A row with an open question is in it as a new tune, so wait for every
   * answer before a write.
   */
  rowsToWrite: RowToWrite[]
}

/**
 * Compare every included row with the catalog and with the rows before it, using each answer
 * before the next row is read. `fixtures/import/README.md` holds the rules for every client.
 */
function reviewNames(
  rows: readonly ReviewRow[],
  catalog: readonly CatalogEntry[],
  answers: Answers,
  chooseAnswer: ChooseAnswer = (row) => answers.get(row) ?? null,
): SameNameReview {
  const ofCatalog = targetsOfCatalog(catalog)
  const targets = new TargetsByName()
  for (const { target, names } of ofCatalog.values()) targets.add(target, names)

  const questions: Question[] = []
  // By key, so a row that another merges into is replaced in its own place.
  const rowsToWrite = new Map<string, RowToWrite>()
  const listCandidate = (row: ReviewRow): Candidate => ({
    id: candidateId('list', row.key),
    from: 'list',
    archived: false,
    tune: row,
  })

  rows.forEach((row, index) => {
    if (!row.included) return
    const ownTitles = [row.tune.title, ...row.tune.alternateTitles]
    const names = foldedNames(ownTitles)
    const details = detailsOf(row.tune)
    const given = answers.get(row.key)
    // The person chose the tune, not its name, so a sync that renames it changes nothing.
    const chosenTune = given?.kind === 'merge' ? ofCatalog.get(given.with)?.target : undefined
    const matches = targets.matching(names, details, chosenTune)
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
      rowsToWrite.set(merged.key, {
        ...merged,
        mergeInto: null,
        ownTitles: rowsToWrite.get(merged.key)?.ownTitles ?? ownTitles,
      })
      mergeTarget.candidate = listCandidate(merged)
      mergeTarget.details = detailsOf(merged.tune)
    } else {
      const mergeInto = mergeTarget?.candidate.tune ?? null
      rowsToWrite.set(row.key, { ...row, mergeInto, ownTitles })
    }
    targets.add(
      mergeTarget ?? { order: catalog.length + index, candidate: listCandidate(row), details },
      names,
    )
  })

  return { questions, rowsToWrite: [...rowsToWrite.values()] }
}

/**
 * Find the questions about rows that share a name with a catalog tune or an earlier row, and the
 * rows that Add writes with the answers so far. A title never identifies a tune, so nothing
 * merges without an answer. Call it on every render, and write from its result: `answers` alone
 * can still name a tune that is gone. Give it the rows as they were found, before their tunings
 * are settled.
 */
export function reviewSameNames(
  rows: readonly ReviewRow[],
  catalog: readonly CatalogEntry[],
  answers: Answers,
): SameNameReview {
  return reviewNames(rows, catalog, answers)
}

/** The rows whose answer merges them into a catalog tune that `catalog` no longer has. */
export function rowsOfGoneTunes(
  asked: readonly Question[],
  catalog: readonly CatalogEntry[],
): string[] {
  const ofCatalog = targetsOfCatalog(catalog)
  return asked.flatMap(({ row, candidates, answer }) => {
    if (answer?.kind !== 'merge' || ofCatalog.has(answer.with)) return []
    const chosen = candidates.find(({ id }) => id === answer.with)
    return chosen?.from === 'catalog' ? row : []
  })
}

/**
 * The answers that the questions use now, to store in place of the ones before. Without this, an
 * answer to a question that went away would settle a new question that the person never saw.
 */
export function currentAnswers(questions: readonly Question[]): Map<string, Answer> {
  return withAnswers(new Map(), questions)
}

/**
 * The answers that still hold with a changed catalog. Keep Both was given for the tunes that the
 * person saw, so its row asks again when another catalog tune has the name.
 *
 * @param asked - The questions with the catalog before.
 */
export function answersForCatalog(
  rows: readonly ReviewRow[],
  catalog: readonly CatalogEntry[],
  answers: Answers,
  asked: readonly Question[],
): Answers {
  const seen = new Map(
    asked.map(({ row, candidates }) => [row, new Set(candidates.map(({ id }) => id))]),
  )
  const outdated = new Set(
    reviewSameNames(rows, catalog, answers).questions.flatMap(({ row, candidates, answer }) =>
      answer?.kind === 'keepBoth' &&
      candidates.some(({ id, from }) => from === 'catalog' && !seen.get(row)?.has(id))
        ? row
        : [],
    ),
  )
  return outdated.size === 0 ? answers : new Map([...answers].filter(([row]) => !outdated.has(row)))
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
  const { questions } = reviewNames(rows, catalog, answers, (row, candidates) => {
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
  return withAnswers(
    answers,
    reviewNames(rows, catalog, answers, () => ({ kind: 'keepBoth' })).questions,
  )
}
