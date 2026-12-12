import { Shuffle } from 'lucide-react'
import { NOTHING_PLAYS, SHUFFLE, willPlayLabel } from './listPlayCopy'
import type { ListItemView } from './useLists'
import { usePlaylistReport } from './usePlaylistReport'
import { usePlaybackEngine, useEngineState } from '../player/PlaybackEngineProvider'
import { PAUSE, PLAY } from '../player/transportCopy'
import { usePlayer } from '../player/usePlayer'
import { useActiveQueueFor, usePlaybackQueue } from '../player/usePlaybackQueue'
import { useRecordState } from '../capture/RecordState'
import { messageFor } from '../../ui/useAction'
import { Button } from '../../ui/Button'
import { ActionButtonRow } from '../../ui/ActionButtonRow'
import { TransportMark } from '../../ui/rowGlyphs'

/**
 * Play and Shuffle for a list, over the line that says how many of its tunes will play. While
 * the list plays, Play pauses and resumes it; Shuffle always starts it over shuffled. While the
 * list's link plays, Pause stays in place, disabled: only the embed's own controls pause it. A
 * link the bar stopped shows Play, which loads it again as the bar's Play does. With nothing to
 * play, and the list not playing, only the line shows.
 */
export function ListPlayRow({
  listId,
  rows,
  onError,
}: {
  listId: string
  /** The rows the list shows, in order. */
  rows: readonly ListItemView[]
  onError: (message: string) => void
}) {
  const playback = usePlaybackQueue()
  const engine = usePlaybackEngine()
  const playing = useEngineState(engine, (state) => state.playing)
  const recording = useRecordState().recording
  const report = usePlaylistReport(rows)
  const run = useActiveQueueFor({ kind: 'list', listId })
  const active = run !== null
  const player = usePlayer()
  const onLink = run?.settled === true && player.item?.kind === 'link'
  const linkPlays = onLink && !player.linkStopped
  const pausing = active && (playing || linkPlays)
  const nothingPlays = report?.playable.length === 0
  const disabled = !report || nothingPlays || recording

  // The player keeps a tune whose recording lost its place, which the report of a fresh start
  // leaves out.
  const loadedTuneId = run?.settled ? run.key : null
  const playable = new Set(report?.playable)
  const willPlay = rows.filter(
    ({ tune }) => playable.has(tune.id) || tune.id === loadedTuneId,
  ).length

  const start = (shuffle: boolean) => playback.startList(listId, { shuffle })
  const failed = (caught: unknown) => onError(messageFor(caught))

  return (
    <div data-list-play className="flex flex-col gap-1 px-4 pb-2">
      {(active || !nothingPlays) && (
        // Held in place, unseen, while the sources read, so the rows under it do not shift.
        <div className={report || active ? undefined : 'invisible'}>
          <ActionButtonRow>
            <Button
              variant="primary"
              glyph={<TransportMark shape={pausing ? 'pause' : 'play'} className="size-4" />}
              label={pausing ? PAUSE : PLAY}
              fullWidth
              // Until the next tune loads, the engine holds the one being left.
              isDisabled={run ? !run.settled || recording || linkPlays : disabled}
              // Playing is its own confirmation.
              showDone={false}
              onFailed={failed}
              onPress={() => {
                if (!active) return start(false)
                if (pausing) engine.pause()
                else if (onLink) player.restartLink()
                else engine.play()
              }}
            />
            <Button
              variant="secondary"
              icon={Shuffle}
              label={SHUFFLE}
              fullWidth
              isDisabled={disabled}
              showDone={false}
              onFailed={failed}
              onPress={() => start(true)}
            />
          </ActionButtonRow>
        </div>
      )}
      {/* Held at its height while the sources read, so the rows under it do not shift. */}
      <div className="flex min-h-(--size-regular) items-center">
        {report && (
          <p className="t-secondary text-secondary">
            {willPlay === 0 ? NOTHING_PLAYS : willPlayLabel(willPlay, report.total)}
          </p>
        )}
      </div>
    </div>
  )
}
