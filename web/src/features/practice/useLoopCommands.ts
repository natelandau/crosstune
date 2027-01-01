import { addLoop, removeLoop } from '../../commands/loops'
import { LOOP_LIMIT, LoopRefusedError, NO_ROOM, RowGoneError } from '../../commands/messages'
import { captureDatabaseFailure } from '../../db/captureDatabaseFailure'
import { useDb } from '../../db/DbProvider'
import type { LocalRecordingLoop } from '../../db/types'
import {
  newLoop,
  spanFields,
  type Bounds,
  type NewLoop,
  type PlacedLoop,
} from '../../domain/loopModel'
import { INSIDE_LOOP, LOOP_CREATED, LOOP_NOT_SAVED } from './practiceCopy'
import type { LoopPlayback } from './useLoopPlayback'

/** Why New Loop makes no loop, or null when it would make one. */
export function NEW_LOOP_REASON(result: NewLoop, nameOf: (id: string) => string): string | null {
  switch (result.kind) {
    case 'span':
      return null
    case 'inside':
      return INSIDE_LOOP(nameOf(result.id))
    case 'noRoom':
      return NO_ROOM
    case 'atCap':
      return LOOP_LIMIT
  }
}

/** The loop commands that act at a time they are given, never at a playhead of their own. */
export interface LoopActions {
  placed: readonly PlacedLoop[]
  selected: LocalRecordingLoop | null
  /**
   * Makes the loop New loop offers at `atMs`, selects it, and says so. Returns where it went,
   * or why it could not.
   */
  create: (atMs: number) => NewLoop
  /** Deletes the loop `id`, the selected one by default. */
  remove: (id?: string) => void
  /**
   * Shows a failed loop write, a refusal in its own words, and records a failure nobody expects.
   * Every loop write reports here.
   */
  report: (error: unknown) => void
}

export interface LoopCommands extends Omit<LoopActions, 'create'> {
  /** Where New loop would go now, or why it cannot. */
  result: NewLoop
  /** `create` at `atMs`, the playhead by default. */
  create: (atMs?: number) => NewLoop
}

/**
 * New Loop and Delete Loop at the playhead, for loop editing's main button. Times are on the source
 * timeline; `loops` is sorted by start.
 */
export function useLoopCommands({
  playheadMs,
  ...options
}: Parameters<typeof useLoopActions>[0] & { playheadMs: number }): LoopCommands {
  const actions = useLoopActions(options)
  const result = newLoop(playheadMs, actions.placed, options.bounds)
  return { ...actions, result, create: (atMs = playheadMs) => actions.create(atMs) }
}

/**
 * New Loop and Delete Loop, shared by loop editing and practice's keys. Times are on
 * the source timeline; `loops` is sorted by start.
 */
export function useLoopActions({
  recordingId,
  loops,
  placed,
  playback,
  bounds,
  announce,
  onCreated,
  onError,
}: {
  recordingId: string
  loops: readonly LocalRecordingLoop[]
  /** `loops` as placed on the timeline, kept by the caller so it is laid out once per change. */
  placed: readonly PlacedLoop[]
  playback: LoopPlayback
  bounds: Bounds
  announce: (text: string) => void
  onCreated?: (id: string) => void
  onError: (message: string) => void
}): LoopActions {
  const db = useDb()
  const selected = loops.find((l) => l.id === playback.selectedId) ?? null

  const report = (error: unknown) => {
    // Practice goes with its recording, so a write refused for that reason needs no word.
    if (error instanceof RowGoneError) return
    if (error instanceof LoopRefusedError) {
      onError(error.message)
      return
    }
    captureDatabaseFailure(error)
    onError(LOOP_NOT_SAVED)
  }

  const create = (atMs: number): NewLoop => {
    const made = newLoop(atMs, placed, bounds)
    if (made.kind !== 'span') return made
    addLoop(db, recordingId, spanFields(made.span))
      .then((id) => {
        playback.select(id)
        announce(LOOP_CREATED)
        onCreated?.(id)
      })
      .catch(report)
    return made
  }

  const remove = (id = selected?.id) => {
    if (id) removeLoop(db, id).catch(report)
  }

  return { placed, selected, create, remove, report }
}
