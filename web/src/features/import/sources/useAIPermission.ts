import Dexie from 'dexie'
import { useRef } from 'react'
import { useAuthSession } from '../../../auth/AuthContext'
import { setAIAllowed, settingsId, withdrawAIAnswer } from '../../../commands/settings'
import { useDb } from '../../../db/DbProvider'
import { getAITurnedOff } from '../../../db/meta'
import { isAIAllowed, type AIReadKind } from '../../../db/types'
import { useSyncEngine } from '../../../sync/SyncProvider'
import {
  aiAnswersFor,
  keyOfQuestion,
  type AIQuestion,
  type GivenAnswer,
  type NoStore,
  type YesStore,
} from './aiAnswers'

/** The longest that a press waits for the answers that other devices gave. */
export const LONGEST_SYNC_WAIT_MS = 5000

/** Whether AI may read what the person gives, and their answers to the question about it. */
export interface AIPermission {
  /**
   * Whether the answer stored on this device is a yes. Ask before each send, as an answer can
   * change while a photo or a list waits.
   */
  isAllowed: (kind: AIReadKind) => Promise<boolean>
  /**
   * Whether the answer is a yes once the answers of other devices are here. Ask at each press that
   * can start a read. When they do not come in time, only a yes to the same question in this
   * import counts.
   */
  isAllowedNow: (question: AIQuestion) => Promise<boolean>
  /**
   * Whether the person turned AI off on this device. Only for what the review says, and for which
   * failures are reported.
   */
  isTurnedOff: () => Promise<boolean>
  /** True for a list whose last answer is no, also when the person allows others. */
  isKeptFromAI: (text: string) => boolean
  allow: (question: AIQuestion) => GivenAnswer
  refuse: (question: AIQuestion) => GivenAnswer
  /** Call it when a yes is used, so a later no to its question does not take it back. */
  keepYes: (kind: AIReadKind) => void
  /** Forget the answers of the last import, but take back a yes whose no was not saved. */
  startImport: () => Promise<void>
}

/** Hold what the person allows AI to read in an import. */
export function useAIPermission(): AIPermission {
  const db = useDb()
  const { userId } = useAuthSession()
  const engine = useSyncEngine()
  const answers = aiAnswersFor(db)
  /** The last answer to each question in this import, by its key. */
  const givenHere = useRef(new Map<string, boolean>())

  const isStoredYes = async (kind: AIReadKind) => {
    try {
      return isAIAllowed(await db.user_settings.get(settingsId(userId)), kind)
    } catch (error) {
      // Nothing is sent on an answer that cannot be read. The person is asked again.
      if (error instanceof Dexie.DexieError) return false
      throw error
    }
  }
  const isAllowed = async (kind: AIReadKind) => {
    // The write that takes a yes back can still run, or fail, and can begin during the read.
    if (answers.isTakenBack(kind)) return false
    // The off of the switch in Settings can still wait for an older answer.
    await answers.written()
    return (await isStoredYes(kind)) && !answers.isTakenBack(kind)
  }
  const isStoredOff = async () => {
    try {
      return await getAITurnedOff(db)
    } catch (error) {
      if (error instanceof Dexie.DexieError) return false
      throw error
    }
  }
  const yesStore: YesStore = {
    // Runs among the writes, so it must not wait for them.
    read: async (kind) => ({
      isAllowed: await isStoredYes(kind),
      isTurnedOff: await isStoredOff(),
    }),
    storeYes: (kind) => setAIAllowed(db, userId, kind, true),
  }
  const noStore: NoStore = {
    storeNo: (kind, wasTurnedOff) => setAIAllowed(db, userId, kind, false, { wasTurnedOff }),
    withdrawYes: (kind) => withdrawAIAnswer(db, userId, kind),
  }
  const pullInTime = async () => {
    let timer: ReturnType<typeof setTimeout> | undefined
    const timeUp = new Promise<boolean>((resolve) => {
      timer = setTimeout(() => resolve(false), LONGEST_SYNC_WAIT_MS)
    })
    try {
      return await Promise.race([engine.pullLatest(), timeUp])
    } finally {
      clearTimeout(timer)
    }
  }

  return {
    isAllowed,
    isAllowedNow: async (question) => {
      const key = keyOfQuestion(question)
      // A no leaves an older yes in the store when the question came only for want of a sync.
      if (givenHere.current.get(key) === false) return false
      const isPulled = await pullInTime()
      return (isPulled || givenHere.current.get(key) === true) && (await isAllowed(question.kind))
    },
    isTurnedOff: async () => {
      await answers.written()
      return isStoredOff()
    },
    isKeptFromAI: answers.isKeptFromAI,
    allow: (question) => {
      givenHere.current.set(keyOfQuestion(question), true)
      return answers.allow(question, yesStore)
    },
    refuse: (question) => {
      givenHere.current.set(keyOfQuestion(question), false)
      return answers.refuse(question, noStore)
    },
    keepYes: answers.keepYes,
    startImport: () => {
      givenHere.current.clear()
      return answers.startImport(noStore)
    },
  }
}
