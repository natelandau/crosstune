import type { CrosstuneDb } from '../../../db/schema'
import type { AIReadKind } from '../../../db/types'
import { spacelessTextKey } from '../textKey'

/** What the person is asked to let AI read: photos, or one list in text. */
export type AIQuestion = { kind: 'photos' } | { kind: 'text'; text: string }

/** What is stored about AI for one kind. */
export interface StoredPermission {
  isAllowed: boolean
  /** Whether the person turned AI off on this device. A yes clears it. */
  isTurnedOff: boolean
}

/** All that a yes may do to the store. */
export interface YesStore {
  read: (kind: AIReadKind) => Promise<StoredPermission>
  storeYes: (kind: AIReadKind) => Promise<void>
}

/** All that a no may do to the store. It has no way to store a yes. */
export interface NoStore {
  /** `wasTurnedOff` is whether the yes that the no takes back cleared that AI was turned off. */
  storeNo: (kind: AIReadKind, wasTurnedOff: boolean) => Promise<void>
  /** Do not send the last yes to other devices, when the store held a yes before it too. */
  withdrawYes: (kind: AIReadKind) => Promise<void>
}

/** A yes that nothing was read with yet, so a no to the same question takes it back. */
interface OpenYes {
  /** The key of its question. */
  question: string
  isTakenBack: boolean
  /** What was stored before it, once that was read. */
  before: StoredPermission | null
  isStored: boolean
  /** How many presses of Allow have a write that has not ended. */
  waitingWrites: number
}

export interface GivenAnswer {
  /** Whether no other answer came since. */
  isLast: () => boolean
  /** Ends once the store follows the answer. The writes run in the order of the answers. */
  saved: Promise<void>
}

/** The person's answers. Give each at the press, before any wait, as the order of them decides. */
export interface AIAnswers {
  allow: (question: AIQuestion, store: YesStore) => GivenAnswer
  refuse: (question: AIQuestion, store: NoStore) => GivenAnswer
  /** Call it when a yes is used, so a later no to its question does not take it back. */
  keepYes: (kind: AIReadKind) => void
  /** True for a list whose last answer is no, also when the person allows others. */
  isKeptFromAI: (text: string) => boolean
  /** True for a yes that was taken back while the store can still hold it. */
  isTakenBack: (kind: AIReadKind) => boolean
  /** Forget the answers of the last import, but take back a yes whose no was not saved. */
  startImport: (store: NoStore) => Promise<void>
  /** Run the write of the switch in Settings after the older answers, and let it replace them. */
  replaceAll: (write: () => Promise<void>) => Promise<void>
  /** Ends once the store follows every answer given so far. A write that failed does not reject. */
  written: () => Promise<unknown>
}

/** Hold the person's answers to the questions about AI in an import. */
export function createAIAnswers(): AIAnswers {
  let answerCount = 0
  const keptLists = new Set<string>()
  const openYeses = new Map<AIReadKind, OpenYes>()
  let lastWrite: Promise<unknown> = Promise.resolve()

  const writeNext = (write: () => Promise<void>): Promise<void> => {
    const written = lastWrite.then(write)
    // The caller gets the error. The next write must run all the same.
    lastWrite = written.catch(() => undefined)
    return written
  }
  const countAnswer = () => {
    answerCount += 1
    const count = answerCount
    return () => count === answerCount
  }
  const takeBack = (kind: AIReadKind, store: NoStore): Promise<void> => {
    const openYes = openYeses.get(kind)
    if (!openYes) return Promise.resolve()
    return writeNext(async () => {
      if (!openYes.isTakenBack) return
      const { before, isStored } = openYes
      if (isStored && before?.isAllowed) await store.withdrawYes(kind)
      else if (isStored && before) await store.storeNo(kind, before.isTurnedOff)
      openYes.isStored = false
      // A yes can have come during the write, to this entry or to a new one of the same kind.
      if (openYes.isTakenBack && openYeses.get(kind) === openYes) openYeses.delete(kind)
    })
  }

  return {
    allow: (question, { read, storeYes }) => {
      const { kind } = question
      const key = keyOfQuestion(question)
      if (kind === 'text') keptLists.delete(key)
      const openYes = openYeses.get(kind) ?? {
        question: key,
        isTakenBack: false,
        before: null,
        isStored: false,
        waitingWrites: 0,
      }
      openYes.waitingWrites += 1
      openYes.question = key
      openYes.isTakenBack = false
      openYeses.set(kind, openYes)
      const isLast = countAnswer()
      const saved = writeNext(async () => {
        try {
          const now = await read(kind)
          // A sync can have stored the answer of another device since. Only the yes that is still
          // there from this import is not an answer from before it.
          if (!openYes.isStored || !now.isAllowed) {
            openYes.before = now
            openYes.isStored = false
          }
          if (openYes.isTakenBack) return
          await storeYes(kind)
          openYes.isStored = true
        } finally {
          openYes.waitingWrites -= 1
        }
      })
      return { isLast, saved }
    },
    refuse: (question, store) => {
      const { kind } = question
      const key = keyOfQuestion(question)
      if (kind === 'text') keptLists.add(key)
      const openYes = openYeses.get(kind)
      if (openYes?.question === key) openYes.isTakenBack = true
      return { isLast: countAnswer(), saved: takeBack(kind, store) }
    },
    keepYes: (kind) => void openYeses.delete(kind),
    isKeptFromAI: (text) => keptLists.has(spacelessTextKey(text)),
    isTakenBack: (kind) => {
      const openYes = openYeses.get(kind)
      return openYes?.isTakenBack === true && openYes.before?.isAllowed === false
    },
    startImport: async (store) => {
      keptLists.clear()
      // A yes that is not stored yet stays open, as a no can still come before its write ends.
      const saves: Promise<void>[] = []
      for (const [kind, { isTakenBack, isStored, waitingWrites }] of openYeses) {
        if (isTakenBack) saves.push(takeBack(kind, store))
        else if (isStored && waitingWrites === 0) openYeses.delete(kind)
      }
      await Promise.all(saves)
    },
    replaceAll: (write) =>
      writeNext(async () => {
        await write()
        for (const [kind, openYes] of openYeses) {
          openYes.isStored = false
          // Only a yes that was given after the switch can still wait.
          if (openYes.waitingWrites === 0) openYeses.delete(kind)
        }
      }),
    written: () => lastWrite,
  }
}

/** Tell one question from another. White space in a list does not make another question. */
export function keyOfQuestion(question: AIQuestion): string {
  return question.kind === 'text' ? spacelessTextKey(question.text) : ''
}

const answersByDatabase = new WeakMap<CrosstuneDb, AIAnswers>()

/**
 * Give the answers of the account that a database belongs to. They outlive the sheet of an import,
 * so the next one can take back a yes whose no was not saved.
 */
export function aiAnswersFor(db: CrosstuneDb): AIAnswers {
  const known = answersByDatabase.get(db)
  if (known) return known
  const answers = createAIAnswers()
  answersByDatabase.set(db, answers)
  return answers
}
