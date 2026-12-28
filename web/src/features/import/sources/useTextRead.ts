import { useCallback, useRef } from 'react'
import { useSyncEngine } from '../../../sync/SyncProvider'
import { textKey } from '../textKey'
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
  /** Keep the person's answer to the question about one text: whether AI may read it. */
  answerQuestion: (text: string, isAllowed: boolean) => void
  /** True for a text that the person kept from AI, also when they allow others. */
  isKeptFromAI: (text: string) => boolean
  /** Stop the reads and forget the answers of AI and the person, for an import that ends. */
  stop: () => void
}

/**
 * What tells one list from another for the person's no. Every run of white space counts as one
 * space, so a list with other spaces or line ends is not sent as if it were a new one.
 */
function keptKey(text: string): string {
  return text.trim().replace(/\s+/g, ' ')
}

/** Read lists in text with AI. A read goes on when the person leaves its page, as it can count. */
export function useTextRead(): TextRead {
  const engine = useSyncEngine()
  /** The answer for each text, by its key, also while its read is under way. */
  const answers = useRef(new Map<string, Promise<AIReadResult>>())
  /** The keys of the texts that the person kept from AI. */
  const keptKeys = useRef(new Set<string>())
  const stopper = useRef<AbortController | null>(null)

  const stop = useCallback(() => {
    stopper.current?.abort()
    stopper.current = null
    answers.current.clear()
    keptKeys.current.clear()
  }, [])

  return {
    hasRead: (text) => answers.current.has(textKey(text)),
    answerQuestion: (text, isAllowed) => {
      if (isAllowed) keptKeys.current.delete(keptKey(text))
      else keptKeys.current.add(keptKey(text))
    },
    isKeptFromAI: (text) => keptKeys.current.has(keptKey(text)),
    read: async (text, { isAllowed, onSend, onIdle }) => {
      const key = textKey(text)
      const known = answers.current.get(key)
      if (known) return known
      stopper.current ??= new AbortController()
      const { signal } = stopper.current
      const onResult = onSend()
      const answer = readWithAI({ text }, { send: engine.readTunes, isAllowed, signal })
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
