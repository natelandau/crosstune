import { useState } from 'react'
import type { ReportFailure } from '../../ui/useFailureReport'
import type { Source } from '../../usage/events'
import { useTuneMatches, type TuneMatches } from '../catalog/useTuneMatches'
import { RECORDING_NOT_LINKED } from '../tune/linkRecordingCopy'
import { tuneNotAddedMessage } from '../tune/tuneScreenCopy'
import { useCreateTune } from '../tune/useCreateTune'

export interface FileRecording {
  query: string
  setQuery: (query: string) => void
  /** The catalog narrowed by the query, and what the search offers beyond the matches. */
  matches: TuneMatches
  /** Creates a tune by `title` and files the recording under it. */
  create: (title: string) => void
}

/**
 * Search for the tune a recording belongs to, or start a new one to file it under. A create
 * outlives the picker that asked for it, so a refusal goes to the page's `report`.
 */
export function useFileRecording(
  recordingId: string,
  source: Source,
  report: ReportFailure,
): FileRecording {
  const createTune = useCreateTune()
  const [query, setQuery] = useState('')
  const matches = useTuneMatches(query)

  const create = (title: string) => {
    createTune({ title, source, recordingId }).then(
      ({ filingError }) => {
        if (filingError) void report({ message: RECORDING_NOT_LINKED, cause: filingError })
      },
      (caught: unknown) => void report({ message: tuneNotAddedMessage(title), cause: caught }),
    )
  }

  return { query, setQuery, matches, create }
}
