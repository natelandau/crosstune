import { memo, useCallback, useId, useMemo, useState, type ReactNode } from 'react'
import { capoLabel, tuningLabel } from '../../../domain/instruments'
import { foldText, sameText } from '../../../text/fold'
import { Button } from '../../../ui/Button'
import { ChosenMark } from '../../../ui/ChosenMark'
import { Group } from '../../../ui/form/Group'
import { Menu } from '../../../ui/Menu'
import { useLatest } from '../../../ui/useLatest'
import {
  answerResult,
  HOW_MERGING_WORKS,
  KEEP_BOTH,
  KEEP_BOTH_FOR_ALL,
  keepBothName,
  keepBothNote,
  MERGE,
  MERGE_ALL,
  MERGE_HELP_URL,
  MERGE_WITH_WHICH,
  mergeName,
  mergeNote,
  MERGES_BOTH_LINKS,
  MERGES_INTO_ONE,
  NO_DETAILS,
  SAME_NAME_QUESTION,
  sameNameHeader,
  sameNameInCatalog,
  sameNameInList,
  THIS_LIST,
  trackOfList,
  tracksWithOneName,
  tuneOfList,
  YOUR_CATALOG,
} from '../importCopy'
import { ImportHelp } from '../ImportHelp'
import { hasBothLinks, mergeChanges } from './merge'
import type { ReviewRow } from './reviewModel'
import type { Answer, Candidate, Question } from './sameName'
import { catalogDetails, foundDetails } from './tuneDetails'
import { useMergeTargets } from './useMergeTargets'
import type { ReviewSession } from './useReview'

/** The questions about rows that share a name with a catalog tune or an earlier row. */
export function SameNameQuestions({
  review,
  names,
  isPlaylist,
  renderTitle,
}: {
  review: ReviewSession
  /** True for the tracks of a playlist, which the questions call tracks. */
  isPlaylist: boolean
  /** What the controls of each row call it, by its key. */
  names: ReadonlyMap<string, string>
  /** Draws the row that a question is about, over its details. */
  renderTitle: (row: ReviewRow) => ReactNode
}) {
  const { questions, rows, rowsToWrite, played, tunings, tuningAnswer } = review
  const targets = useMergeTargets(questions)
  const changes = useMemo(
    () => targets && mergeChanges(rowsToWrite, ({ tune }) => targets.links.get(tune.id) ?? []),
    [rowsToWrite, targets],
  )
  const placed = useMemo(
    () => new Map(rows.map((row, index) => [row.key, { row, place: index + 1 }])),
    [rows],
  )
  const placeName = (key: string) =>
    (isPlaylist ? trackOfList : tuneOfList)(placed.get(key)?.place ?? 0)
  const reviewRef = useLatest(review)
  /** The row whose answer a screen reader still has to hear about. */
  const [unannounced, setUnannounced] = useState<string | null>(null)
  const [announced, setAnnounced] = useState<AnnouncedAnswer | null>(null)
  const answer = useCallback(
    (row: string, next: Answer) => {
      reviewRef.current.answer(row, next)
      setUnannounced(row)
    },
    [reviewRef],
  )

  const inCatalog = questions.filter(({ candidates }) =>
    candidates.some(({ from }) => from === 'catalog'),
  ).length
  const inList = questions.length - inCatalog
  const tracks = isPlaylist ? tracksOfOneName(questions, (key) => placed.get(key)?.row) : null

  const candidateOf = (row: ReviewRow, candidate: Candidate): CandidateLine => {
    const isRow = candidate.from === 'list'
    const title = isRow ? candidate.tune.tune.title.trim() : candidate.tune.tune.title
    const details = isRow
      ? foundDetails(candidate.tune.tune, played, null)
      : catalogDetails(
          candidate.tune,
          targets?.recordingCounts.get(candidate.tune.tune.id) ?? 0,
          played,
        )
    return {
      id: candidate.id,
      label: isRow ? placeName(candidate.tune.key) : YOUR_CATALOG,
      // Another name of the tune can be the one that matches.
      title: sameText(title, row.tune.title) ? null : title,
      details: details || NO_DETAILS,
    }
  }

  const noteOf = (row: ReviewRow, { answer: given, candidates }: Question): string | null => {
    if (given === null) return null
    if (given.kind === 'keepBoth') return keepBothNote(row.tune.title.trim(), candidates.length)
    const chosen = candidates.find(({ id }) => id === given.with)
    if (chosen?.from === 'list') {
      return hasBothLinks(chosen.tune.tune, row.tune) ? MERGES_BOTH_LINKS : MERGES_INTO_ONE
    }
    const change = changes?.get(row.key)
    return change
      ? mergeNote(
          change,
          {
            tuning: (instrument) => tuningLabel(instrument, played),
            capo: (instrument) => capoLabel(instrument, played),
          },
          tuningAnswer === null && tunings.waiting.includes(row.key),
        )
      : null
  }

  // Once for each answer, not again when a later edit changes what the merge adds.
  if (unannounced !== null && targets) {
    const question = questions.find(({ row }) => row === unannounced)
    const row = placed.get(unannounced)?.row
    const note = question && row ? noteOf(row, question) : null
    setUnannounced(null)
    setAnnounced(
      question?.answer && note !== null
        ? {
            row: unannounced,
            answer: question.answer,
            text: answerResult(names.get(unannounced) ?? '', note),
          }
        : null,
    )
  } else if (announced) {
    // Only a change to the text is heard, so an answer that no longer holds takes its text away.
    const current = questions.find(({ row }) => row === announced.row)?.answer
    if (!current || !isSameAnswer(current, announced.answer)) setAnnounced(null)
  }
  if (questions.length === 0) return null

  return (
    <>
      <p role="status" className="sr-only">
        {announced?.text}
      </p>
      <div className="px-4 pt-4">
        {inCatalog > 0 && <p className="t-body font-semibold">{sameNameInCatalog(inCatalog)}</p>}
        {inList > 0 && (
          <p className="t-body font-semibold">
            {tracks === null ? sameNameInList(inList) : tracksWithOneName(tracks)}
          </p>
        )}
        <p className="t-body pt-1">{SAME_NAME_QUESTION}</p>
      </div>
      <ImportHelp label={HOW_MERGING_WORKS} href={MERGE_HELP_URL} />
      <Group header={sameNameHeader(questions.length)}>
        {questions.length > 1 && (
          <div className="flex flex-wrap gap-2 px-4 py-2">
            <Button variant="secondary" label={MERGE_ALL} onPress={review.mergeAll} />
            <Button variant="secondary" label={KEEP_BOTH_FOR_ALL} onPress={review.keepBothForAll} />
          </div>
        )}
        {questions.map((question) => {
          const row = placed.get(question.row)?.row
          if (!row) return null
          const isInList = question.candidates.some(({ from }) => from === 'list')
          return (
            <div key={row.key}>
              {renderTitle(row)}
              <QuestionAnswers
                row={row.key}
                title={row.tune.title.trim()}
                name={names.get(row.key) ?? row.tune.title.trim()}
                label={isInList ? placeName(row.key) : THIS_LIST}
                details={foundDetails(row.tune, played, null) || NO_DETAILS}
                candidates={question.candidates.map((candidate) => candidateOf(row, candidate))}
                keepsBoth={question.answer?.kind === 'keepBoth'}
                mergesWith={question.answer?.kind === 'merge' ? question.answer.with : null}
                note={noteOf(row, question)}
                onAnswer={answer}
              />
            </div>
          )
        })}
      </Group>
    </>
  )
}

/**
 * How many rows share one name, when the questions about names that are only in the list are all
 * about that name. Null when they are about several names, or when there are none.
 */
function tracksOfOneName(
  questions: readonly Question[],
  rowOf: (key: string) => ReviewRow | undefined,
): number | null {
  const names = new Set<string>()
  const keys = new Set<string>()
  for (const { row, candidates } of questions) {
    if (candidates.some(({ from }) => from === 'catalog')) continue
    names.add(foldText(rowOf(row)?.tune.title ?? ''))
    keys.add(row)
    for (const candidate of candidates) {
      if (candidate.from === 'list') keys.add(candidate.tune.key)
    }
  }
  return names.size === 1 ? keys.size : null
}

/** The answer that a screen reader heard about last. */
interface AnnouncedAnswer {
  row: string
  answer: Answer
  text: string
}

const isSameAnswer = (a: Answer, b: Answer) =>
  a.kind === 'merge' ? b.kind === 'merge' && a.with === b.with : a.kind === b.kind

/** One tune that a row can merge into, as the question shows it. */
interface CandidateLine {
  id: string
  label: string
  /** Null when it has the row's own title. */
  title: string | null
  details: string
}

interface QuestionAnswersProps {
  row: string
  title: string
  /** What the buttons call the row. */
  name: string
  label: string
  details: string
  candidates: CandidateLine[]
  keepsBoth: boolean
  /** The id of the chosen candidate. */
  mergesWith: string | null
  /** What the answer does. */
  note: string | null
  onAnswer: (row: string, answer: Answer) => void
}

const isSameLine = (a: CandidateLine, b: CandidateLine | undefined) =>
  a.id === b?.id && a.label === b.label && a.title === b.title && a.details === b.details

/** Compares the lines by value, as they are made again for each change of any row. */
function isSameQuestion(before: QuestionAnswersProps, after: QuestionAnswersProps): boolean {
  const { candidates, ...rest } = before
  return (
    candidates.length === after.candidates.length &&
    candidates.every((line, index) => isSameLine(line, after.candidates[index])) &&
    Object.entries(rest).every(([name, value]) => after[name as keyof typeof rest] === value)
  )
}

const QuestionAnswers = memo(function QuestionAnswers({
  row,
  title,
  name,
  label,
  details,
  candidates,
  keepsBoth,
  mergesWith,
  note,
  onAnswer,
}: QuestionAnswersProps) {
  const noteId = useId()
  const [only, second] = candidates
  const mergeWith = (id: string) => onAnswer(row, { kind: 'merge', with: id })
  const isMerged = mergesWith !== null
  const mergeButton = {
    label: MERGE,
    name: mergeName(name),
    variant: isMerged ? 'primary' : 'secondary',
    'aria-pressed': isMerged,
    'aria-describedby': isMerged && note ? noteId : undefined,
  } as const
  return (
    <div className="px-4 pb-3">
      <dl className="t-secondary grid grid-cols-[auto_1fr] gap-x-3 gap-y-0.5">
        <Line label={label} text={details} />
        {candidates.map((candidate) => (
          <Line
            key={candidate.id}
            label={candidate.label}
            text={lineText(candidate)}
            isChosen={second !== undefined && candidate.id === mergesWith}
          />
        ))}
      </dl>
      <div className="flex flex-wrap gap-2 pt-2">
        {second ? (
          <Menu
            label={MERGE_WITH_WHICH}
            choiceMode="single"
            trigger={<Button {...mergeButton} />}
            items={candidates.map((candidate) => ({
              id: candidate.id,
              label: candidate.title ?? title,
              description: `${candidate.label}: ${candidate.details}`,
              checked: candidate.id === mergesWith,
              onAction: () => mergeWith(candidate.id),
            }))}
          />
        ) : (
          <Button {...mergeButton} onPress={() => only && mergeWith(only.id)} />
        )}
        <Button
          label={KEEP_BOTH}
          name={keepBothName(name)}
          variant={keepsBoth ? 'primary' : 'secondary'}
          aria-pressed={keepsBoth}
          aria-describedby={keepsBoth && note ? noteId : undefined}
          onPress={() => onAnswer(row, { kind: 'keepBoth' })}
        />
      </div>
      {note && (
        <p id={noteId} className="t-secondary text-secondary pt-2 wrap-break-word">
          {note}
        </p>
      )}
    </div>
  )
}, isSameQuestion)

const lineText = ({ title, details }: CandidateLine) =>
  title === null ? details : `${title} · ${details}`

function Line({
  label,
  text,
  isChosen = false,
}: {
  label: string
  text: string
  isChosen?: boolean
}) {
  return (
    <>
      <dt className="text-secondary">{label}</dt>
      <dd className={`flex min-w-0 items-start gap-2 ${isChosen ? 'font-semibold' : ''}`}>
        <span className="min-w-0 wrap-break-word">{text}</span>
        {isChosen && <ChosenMark />}
      </dd>
    </>
  )
}
