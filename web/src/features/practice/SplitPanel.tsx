import { useId, useMemo } from 'react'
import { MAX_RECORDING_MS, MAX_SPLIT_PIECES } from '../../domain/recordingLimits'
import type { Moving } from '../../ui/moving'
import { formatDuration, formatPreciseDuration } from '../../text/format'
import { Button } from '../../ui/Button'
import { Capsule } from '../../ui/Capsule'
import { useConfirm } from '../../ui/Confirm'
import { ErrorLine } from '../../ui/ErrorLine'
import { PlayerLayout } from '../../ui/player/PlayerLayout'
import { Transport } from '../../ui/player/Transport'
import { ZoomControl } from '../../ui/player/ZoomControl'
import { usePlaybackEngine } from '../player/PlaybackEngineProvider'
import { PAUSE, PLAY } from '../player/transportCopy'
import { CenterLineStrip } from './CenterLineStrip'
import { CONTROLS_CAPPED, EditorHeader, type RecordingEditorProps } from './EditorHeader'
import { OverviewStrip, type OverviewBand } from './OverviewStrip'
import type { ShownPeaks } from '../../ui/player/peaks'
import {
  NEXT_CUT,
  PIECE_MAX_HINT,
  PIECE_MIN_HINT,
  PIECE_OF,
  PREVIOUS_CUT,
  REMOVE_CUT,
  SAVE_SPLIT,
  SPLIT,
  SPLIT_AT,
} from './splitCopy'
import {
  canSave,
  cutRoom,
  pieceAt,
  pieceColor,
  pieces,
  splitReducer,
  type SplitState,
} from './splitModel'
import { useSplitEditor } from './useSplitEditor'

/**
 * Split in place of practice, with the header, focus, and Escape of Trim. The recording page holds the engine at 100% speed and no pitch shift while it shows,
 * so what is heard is exactly where a cut falls.
 */
export function SplitPanel({
  view,
  shown,
  isTop,
  stepOutRef,
  onDone,
  onTrimmedElsewhere,
}: RecordingEditorProps) {
  const engine = usePlaybackEngine()
  const confirm = useConfirm()
  const editor = useSplitEditor({ view, engine, confirm, onDone, onTrimmedElsewhere, isTop })
  const { split, loaded, playing, shownLineMs, saving } = editor
  const low = split.lowMs
  const all = pieces(split)
  const at = pieceAt(split, shownLineMs)
  const piece = all[at]!
  const pieceMs = piece.endMs - piece.startMs
  const tooLong = (ms: number) => split.overLimit && ms > MAX_RECORDING_MS
  const hintId = useId()
  const hint = all.some((p) => tooLong(p.endMs - p.startMs))
    ? PIECE_MAX_HINT
    : !editor.removes && !editor.canAdd && loaded && all.length < MAX_SPLIT_PIECES
      ? PIECE_MIN_HINT
      : null
  const stepped = (action: { type: 'previous' } | { type: 'next' }) =>
    splitReducer(split, action) !== split

  return (
    <PlayerLayout
      mode="split"
      header={
        <EditorHeader
          title={SPLIT}
          saveLabel={SAVE_SPLIT}
          isTop={isTop}
          stepOutRef={stepOutRef}
          saving={saving}
          canSave={canSave(split)}
          onDone={onDone}
          onSave={(track) => void editor.save(track)}
        />
      }
      stage={
        <div data-split className="flex flex-col gap-5">
          <ErrorLine error={editor.error} place="stack" />
          <SplitOverview
            split={split}
            shown={shown}
            line={editor.line}
            halfSpanMs={editor.halfSpanMs}
            current={editor.selectedPiece ?? at}
            onSeek={editor.seekTo}
          />
          <ZoomControl
            canZoomOut={editor.canZoomOut}
            canZoomIn={editor.canZoomIn}
            canFit={editor.pxPerS !== null}
            onZoom={editor.zoom}
            onFit={editor.fit}
          >
            <CenterLineStrip
              shown={shown}
              lowMs={low}
              highMs={split.highMs}
              line={editor.line}
              valueMs={shownLineMs}
              pxPerS={editor.pxPerS}
              halfSpanMs={editor.halfSpanMs}
              cuts={split.cuts}
              roomOf={(index) => cutRoom(split, index)}
              selectedPiece={editor.selectedPiece}
              boxRef={editor.stripBox}
              pinch={editor.pinch}
              disabled={!loaded}
              onScrubStart={editor.scrubStart}
              onScrub={editor.scrub}
              onScrubEnd={editor.scrubEnd}
              onScrubBy={editor.scrubBy}
              onNudge={editor.nudge}
              onMoveCut={editor.moveCut}
              onTogglePiece={editor.togglePiece}
              onPan={editor.panBy}
              pinches={editor.pinches}
            />
          </ZoomControl>
        </div>
      }
      readout={
        <div className={`${CONTROLS_CAPPED} flex flex-col gap-5`}>
          <p
            data-split-readout
            className="t-secondary t-num m-0 flex min-w-0 flex-wrap justify-center gap-x-3"
          >
            <span data-split-time>{formatPreciseDuration(shownLineMs - low)}</span>
            <span>{PIECE_OF(at + 1, all.length)}</span>
            <span>{formatDuration(pieceMs)}</span>
          </p>
          <div className="flex flex-col items-center gap-2">
            <Button
              variant="secondary"
              fullWidth
              label={editor.removes ? REMOVE_CUT : SPLIT_AT(shownLineMs - low)}
              isDisabled={!loaded || (!editor.removes && !editor.canAdd)}
              aria-describedby={hint ? hintId : undefined}
              onPress={editor.pressMain}
            />
            {hint && (
              <p id={hintId} className="t-secondary text-secondary m-0 text-center">
                {hint}
              </p>
            )}
          </div>
          <div className="grid grid-cols-2 gap-3">
            <Button
              label={PREVIOUS_CUT}
              isDisabled={!loaded || !stepped({ type: 'previous' })}
              onPress={editor.previous}
            />
            <Button
              label={NEXT_CUT}
              isDisabled={!loaded || !stepped({ type: 'next' })}
              onPress={editor.next}
            />
          </div>
          {split.cuts.length > 0 && (
            <ul className="m-0 flex list-none flex-wrap justify-center gap-2 p-0">
              {split.cuts.map((cut, index) => (
                <li key={cut}>
                  <Capsule
                    data-split-cut
                    label={formatPreciseDuration(cut - low)}
                    isSelected={index === split.selected}
                    isDisabled={!loaded}
                    onChange={() => editor.toggleCut(index)}
                  />
                </li>
              ))}
            </ul>
          )}
        </div>
      }
      transport={
        <div className={CONTROLS_CAPPED}>
          <Transport
            sides="skip15"
            onSkip={editor.skip}
            playing={playing}
            playLabel={playing ? PAUSE : PLAY}
            disabled={!loaded}
            onTogglePlay={editor.togglePlay}
          />
        </div>
      }
    />
  )
}

/**
 * The whole trimmed recording with the pieces in loop colors under it, numbered, and
 * a line at each cut. A tap moves the line there.
 */
function SplitOverview({
  split,
  shown,
  line,
  halfSpanMs,
  current,
  onSeek,
}: {
  split: SplitState
  shown: ShownPeaks | null
  /** The line on the source timeline. */
  line: Moving<number>
  halfSpanMs: number
  /** The selected piece, else the piece the line is in. */
  current: number
  /** `ms` on the source timeline. */
  onSeek: (ms: number) => void
}) {
  const low = split.lowMs
  const lengthMs = split.highMs - low
  const bands = useMemo<OverviewBand[]>(
    () =>
      // One piece is the whole recording, which needs no tint.
      split.cuts.length === 0
        ? []
        : pieces(split).map((piece, index) => ({
            id: String(index),
            startMs: piece.startMs - low,
            endMs: piece.endMs - low,
            color: pieceColor(index),
            selected: index === current,
            label: String(index + 1),
          })),
    [split, low, current],
  )
  const playhead = useMemo<Moving<number>>(
    () => ({ get: () => line.get() - low, subscribe: line.subscribe }),
    [line, low],
  )
  return (
    <OverviewStrip
      shown={shown}
      lengthMs={lengthMs}
      halfSpanMs={halfSpanMs}
      bands={bands}
      marks={split.cuts.map((cut) => cut - low)}
      labeled
      playhead={playhead}
      onSeek={(ms) => onSeek(low + ms)}
    />
  )
}
