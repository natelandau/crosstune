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

export interface PermissionStore {
  read: (kind: AIReadKind) => Promise<StoredPermission>
  allow: (kind: AIReadKind) => Promise<void>
  /** Store again what a yes replaced. */
  restore: (kind: AIReadKind, before: StoredPermission) => Promise<void>
}

/** A yes that nothing was read with yet, so a no to the same question takes it back. */
interface OpenYes {
  /** The key of its question. */
  question: string
  isTakenBack: boolean
  /** What was stored before it, once that was read. */
  before: StoredPermission | null
  isStored: boolean
}

export interface AIAnswers {
  /**
   * Note an answer. Call it at the press, before any wait, as the order of the calls decides. What
   * it returns tells whether no other answer came since.
   */
  give: (question: AIQuestion, isAllowed: boolean) => () => boolean
  /** Bring what is stored for a kind in line with the last answer, after the writes before. */
  store: (kind: AIReadKind, store: PermissionStore) => Promise<void>
  /** Call it when a yes is used, so a later no to its question does not take it back. */
  keepYes: (kind: AIReadKind) => void
  /** True for a list whose last answer is no, also when the person allows others. */
  isKeptFromAI: (text: string) => boolean
  /** True after a yes was taken back, also when the store still holds it. */
  isTakenBack: (kind: AIReadKind) => boolean
  /** Forget the answers, for a new import. */
  forget: () => void
}

/** Hold the person's answers to the questions about AI in one import. */
export function createAIAnswers(): AIAnswers {
  let answerCount = 0
  const keptLists = new Set<string>()
  const openYeses = new Map<AIReadKind, OpenYes>()
  let lastWrite: Promise<unknown> = Promise.resolve()

  return {
    give: (question, isAllowed) => {
      const { kind } = question
      const key = question.kind === 'text' ? spacelessTextKey(question.text) : ''
      const openYes = openYeses.get(kind)
      if (kind === 'text' && isAllowed) keptLists.delete(key)
      else if (kind === 'text') keptLists.add(key)
      if (!isAllowed) {
        if (openYes?.question === key) openYes.isTakenBack = true
      } else if (openYes) {
        openYes.question = key
        openYes.isTakenBack = false
      } else {
        openYeses.set(kind, { question: key, isTakenBack: false, before: null, isStored: false })
      }
      answerCount += 1
      const count = answerCount
      return () => count === answerCount
    },
    store: (kind, store) => {
      const openYes = openYeses.get(kind)
      if (!openYes) return Promise.resolve()
      const write = lastWrite.then(async () => {
        openYes.before ??= await store.read(kind)
        const { before } = openYes
        if (!openYes.isTakenBack) {
          await store.allow(kind)
          openYes.isStored = true
        } else if (openYes.isStored && !before.isAllowed) {
          await store.restore(kind, before)
          openYes.isStored = false
        }
      })
      // The caller gets the error. The next write must run all the same.
      lastWrite = write.catch(() => undefined)
      return write
    },
    keepYes: (kind) => void openYeses.delete(kind),
    isKeptFromAI: (text) => keptLists.has(spacelessTextKey(text)),
    isTakenBack: (kind) => {
      const openYes = openYeses.get(kind)
      return openYes?.isTakenBack === true && openYes.before?.isAllowed === false
    },
    forget: () => {
      keptLists.clear()
      openYeses.clear()
    },
  }
}
