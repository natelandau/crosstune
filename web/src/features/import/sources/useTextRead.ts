import { useCallback, useRef } from 'react'
import { useSyncEngine } from '../../../sync/SyncProvider'
import { readWithAI, type AIReadResult } from './readWithAI'

interface TextReadCallbacks {
  /** Whether the person allows text to be sent, as it is stored now. Asked before each send. */
  isAllowed: () => Promise<boolean>
  /** Called once the read has ended, also after the person left it. */
  onIdle: () => void
}

export interface TextRead {
  /** True for a text whose read is under way or has ended, so it costs nothing more. */
  hasRead: (text: string) => boolean
  /** Read a text, or give the answer of its read again: each read can cost the person one. */
  read: (text: string, callbacks: TextReadCallbacks) => Promise<AIReadResult>
  /** Stop the read and forget its answer, for an import that ends. */
  stop: () => void
}

/** Read a pasted list with AI. A read goes on when the person leaves its page, as it can count. */
export function useTextRead(): TextRead {
  const engine = useSyncEngine()
  const last = useRef<{ text: string; answer: Promise<AIReadResult> } | null>(null)
  const stopper = useRef<AbortController | null>(null)

  const stop = useCallback(() => {
    stopper.current?.abort()
    stopper.current = null
    last.current = null
  }, [])

  return {
    hasRead: (text) => last.current?.text === text,
    read: async (text, { isAllowed, onIdle }) => {
      if (last.current?.text === text) return last.current.answer
      stopper.current ??= new AbortController()
      const { signal } = stopper.current
      const answer = readWithAI({ text }, { send: engine.readTunes, isAllowed, signal })
      const started = { text, answer }
      last.current = started
      const result = await answer
      // A text that was not sent can be sent after a new yes.
      if (result.kind === 'not_allowed' && last.current === started) last.current = null
      if (!signal.aborted) onIdle()
      return result
    },
    stop,
  }
}
