import { useLiveQuery } from 'dexie-react-hooks'
import { useMemo, useState } from 'react'
import type { Undo } from '../../commands/bulk'
import { linkRecordings } from '../../commands/recordings'
import { useDb } from '../../db/DbProvider'
import { useConfirm } from '../../ui/Confirm'
import type { PickerSubmit } from '../../ui/PickerSheet'
import type { ReportFailure } from '../../ui/useFailureReport'
import { usePickerVisit, type PickerVisitState } from '../../ui/usePickerVisit'
import { useResetOnChange } from '../../ui/useResetOnChange'
import { useAnalytics } from '../../usage/AnalyticsProvider'
import { reportRecordingFiled, reportRecordingUnfiled } from '../recordings/reportRecordingFiled'
import { readRecordingsWithFiles } from '../recordings/useRecordings'
import {
  MOVE,
  moveRecordingMessage,
  moveToTuneTitle,
  RECORDING_NOT_LINKED,
  RECORDING_NOT_UNLINKED,
} from './linkRecordingCopy'
import {
  groupLinkRecordingRows,
  linkRecordingRows,
  type LinkRecordingGroups,
  type LinkRecordingOrigin,
  type LinkRecordingRow,
} from './linkRecordingGroups'

export interface LinkRecordingPicker {
  query: string
  setQuery: (query: string) => void
  /** The recordings to list, grouped and narrowed by the query; null until they are read. */
  groups: LinkRecordingGroups | null
  /**
   * Links an open row to the tune, asking first when that moves it off another tune, or undoes
   * an added row. The sheet stays open, so several go in one visit.
   */
  toggle: (row: LinkRecordingRow) => void
  /**
   * Enter in the search: links the only match when it is still open, or asks first when that
   * would move it from another tune, as Add Tunes adds its only match.
   */
  submit: () => PickerSubmit
  /** The last refusal of a toggle, while the visit that made it is still open. */
  error: string | null
}

const NOTHING_ADDED: ReadonlyMap<string, LinkRecordingOrigin> = new Map()

interface VisitLinks {
  /** Each recording linked in this visit, with the write that puts it back. */
  undos: Map<string, Undo>
}

type Visit = VisitLinks & PickerVisitState

const newVisit = (): VisitLinks => ({ undos: new Map() })

/** Link a musician's other recordings to one tune, several in one visit, from the tune page. */
export function useLinkRecordingPicker(
  open: boolean,
  tune: { id: string; title: string },
  /** The tune page's `useFailureReport`. */
  report: ReportFailure,
): LinkRecordingPicker {
  const db = useDb()
  const analytics = useAnalytics()
  const confirm = useConfirm()
  const [query, setQuery] = useState('')
  const [added, setAdded] = useState(NOTHING_ADDED)
  // A toggle keeps the visit it was made in, so its undo and its mark stay with that visit.
  const visit = usePickerVisit(open, newVisit, report)

  // Reset during render, not an effect, so the next open starts clean instead of flashing the
  // previous visit's search and checks for a frame.
  useResetOnChange(open, () => {
    if (open) {
      setQuery('')
      setAdded(NOTHING_ADDED)
      visit.clearError()
    }
  })

  const views = useLiveQuery(
    async () => (open ? readRecordingsWithFiles(db) : undefined),
    [db, open],
  )
  // Rows are built and their search text folded once per change of the recordings or this
  // visit's links, so a keystroke only filters.
  const rows = useMemo(
    () => (views ? linkRecordingRows(views, tune.id, added) : null),
    [views, tune.id, added],
  )
  const groups = useMemo(() => (rows ? groupLinkRecordingRows(rows, query) : null), [rows, query])

  const mark = (id: string, origin: LinkRecordingOrigin | null) =>
    setAdded((current) => {
      const next = new Map(current)
      if (origin) next.set(id, origin)
      else next.delete(id)
      return next
    })

  const link = async (row: LinkRecordingRow, at: Visit) => {
    const { origin } = row
    if (origin.kind === 'otherTune') {
      const move = await confirm({
        title: moveToTuneTitle(tune.title),
        message: moveRecordingMessage(origin.tuneTitle),
        action: MOVE,
        tone: 'neutral',
      })
      if (!move) return
    }
    const id = row.view.recording.id
    const { moved, undo } = await linkRecordings(db, [id], tune.id)
    for (const before of moved) reportRecordingFiled(analytics, before, tune.id)
    // A recording deleted since the list was read links nothing, so there is nothing to mark.
    if (moved.length === 0 || !visit.isCurrent(at)) return
    at.undos.set(id, undo)
    mark(id, origin)
  }

  const unlink = async (row: LinkRecordingRow, at: Visit) => {
    const id = row.view.recording.id
    const undo = at.undos.get(id)
    if (!undo) return
    await undo()
    at.undos.delete(id)
    // Read back, since the undo leaves a recording unfiled when its earlier tune is gone.
    const after = await db.recordings.get(id)
    if (after && !after.deleted_at && after.tune_id !== tune.id) {
      if (after.tune_id) {
        reportRecordingFiled(analytics, { ...after, tune_id: tune.id }, after.tune_id)
      } else reportRecordingUnfiled(analytics, after)
    }
    if (visit.isCurrent(at)) mark(id, null)
  }

  const toggle = (row: LinkRecordingRow) => {
    visit.change(row.view.recording.id, {
      work: (at) => (row.added ? unlink(row, at) : link(row, at)),
      lateFailure: { message: row.added ? RECORDING_NOT_UNLINKED : RECORDING_NOT_LINKED },
    })
  }

  const submit = (): PickerSubmit => {
    if (!groups) return 'nothing'
    // The tune pickers' rule: a blank search, several matches, or none only closes the keyboard.
    // Every match counts, the added ones included, so Enter never undoes a row.
    const [only] = groups.all
    if (!query.trim() || groups.all.length !== 1 || !only) return 'dismissKeyboard'
    if (only.added) return 'nothing'
    toggle(only)
    return 'picked'
  }

  return { query, setQuery, groups, toggle, submit, error: visit.error }
}
