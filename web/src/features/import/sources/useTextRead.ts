import { useCallback, useRef } from 'react'
import { useSyncEngine } from '../../../sync/SyncProvider'
import { spacelessTextKey, textKey } from '../textKey'
import { isAnswered, readWithAI, type AIReadResult } from './readWithAI'

interface TextReadCallbacks {
  /** Whether the person allows text to be sent, as it is stored now. Asked before each send. */
  isAllowed: () => Promise<boolean>
  /** Called as the text is sent. What it returns gets the answer, also after the person left. */
  onSend: () => (result: AIReadResult) => void
  /** Called once the read has ended, also after the person left it. */
  onIdle: () => void
}

export interface TextRead {
  /** True for a text that AI read, or reads now, so it costs nothing more. */
  hasRead: (text: string) => boolean
  /** Read a text, or give the answer of its read again: each read can cost the person one. */
  read: (text: string, callbacks: TextReadCallbacks) => Promise<AIReadResult>
  /**
   * End the reads of a text that wait for a busy server, for a no to it. White space in it does not
   * count. A request under way goes on, and its answer is kept.
   */
  refuse: (text: string) => void
  /** Stop the reads and forget the answers, for an import that ends. */
  stop: () => void
}

/** Read lists in text with AI. A read goes on when the person leaves its page, as it can count. */
export function useTextRead(): TextRead {
  const engine = useSyncEngine()
  /** The answer for each text, by its key, also while its read is under way. */
  const answers = useRef(new Map<string, Promise<AIReadResult>>())
  /** What ends the reads of each text at a no, by its key without white space. */
  const refusals = useRef(new Map<string, AbortController>())
  const stopper = useRef<AbortController | null>(null)

  const stop = useCallback(() => {
    stopper.current?.abort()
    stopper.current = null
    answers.current.clear()
    refusals.current.clear()
  }, [])

  return {
    hasRead: (text) => answers.current.has(textKey(text)),
    refuse: (text) => {
      const key = spacelessTextKey(text)
      refusals.current.get(key)?.abort()
      // A read after a later yes is a new one.
      refusals.current.delete(key)
    },
    read: async (text, { isAllowed, onSend, onIdle }) => {
      const key = textKey(text)
      const known = answers.current.get(key)
      if (known) return known
      stopper.current ??= new AbortController()
      const { signal } = stopper.current
      const refusalKey = spacelessTextKey(text)
      const refuser = refusals.current.get(refusalKey) ?? new AbortController()
      refusals.current.set(refusalKey, refuser)
      const onResult = onSend()
      const answer = readWithAI(
        { text },
        { send: engine.readTunes, isAllowed, signal, refusal: refuser.signal },
      )
      answers.current.set(key, answer)
      const result = await answer
      // Only a read that AI answered is worth keeping. After any other, the text can be sent again.
      if (!isAnswered(result) && answers.current.get(key) === answer) answers.current.delete(key)
      if (!signal.aborted) {
        onResult(result)
        onIdle()
      }
      return result
    },
    stop,
  }
}
