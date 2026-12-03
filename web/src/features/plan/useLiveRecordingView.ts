import { useLiveQuery } from 'dexie-react-hooks'
import { useDb } from '../../db/DbProvider'
import { readRecordingView, type RecordingView } from '../recordings/useRecordings'

/** Recording `id` with its local file, live; null once gone or with no id, undefined until read. */
export function useLiveRecordingView(id: string | null): RecordingView | null | undefined {
  const db = useDb()
  // This sits above every error boundary, so a failed read answers as gone, never throws.
  // With no id the query reads no table, so it observes nothing.
  const read = useLiveQuery(
    async () =>
      id === null ? undefined : { id, view: await readRecordingView(db, id).catch(() => null) },
    [db, id],
  )
  if (id === null) return null
  // A live query keeps its last answer while a new id reads, so an answer for another id is unread.
  return read?.id === id ? read.view : undefined
}
