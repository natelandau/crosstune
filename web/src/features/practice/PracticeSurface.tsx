import type { CSSProperties, ReactNode } from 'react'
import type { ShownPeaks } from '../../ui/player/peaks'
import { Waveform } from '../../ui/player/Waveform'
import { unusableWhen } from '../../ui/unusable'
import { OverviewStrip } from './OverviewStrip'
import { PracticeWaveform } from './PracticeWaveform'
import type { PracticeCore } from './usePracticeCore'
import type { PracticeLoops } from './usePracticeLoops'
import type { PracticeTimeline } from './usePracticeTimeline'

/** The waveform's ruler and the gap under it, which the bars' height leaves room for. */
const RULER_PX = 20

/** The waveform slot's one height, its ruler included. */
const WAVEFORM_SLOT_PX = 160

/** The whole recording with the view's window on it, or a plain bar until there is a length. */
export function PracticeOverview({
  timeline,
  loops,
  shown,
  blocked,
}: {
  timeline: PracticeTimeline
  loops: PracticeLoops
  shown: ShownPeaks | null
  blocked?: boolean
}) {
  return (
    <div inert={blocked} className={unusableWhen(blocked)}>
      {timeline.halfSpanMs !== null ? (
        <OverviewStrip
          shown={shown}
          lengthMs={timeline.lengthMs}
          halfSpanMs={timeline.halfSpanMs}
          bands={loops.waveformLoops.map((loop) => ({
            id: loop.id,
            startMs: loop.startMs - timeline.bounds.startMs,
            endMs: loop.endMs - timeline.bounds.startMs,
            color: loop.color,
            selected: loop.id === loops.playback.selectedId,
          }))}
          playhead={timeline.playhead}
          onSeek={timeline.seek}
        />
      ) : (
        <div data-overview data-timeline-bar>
          <TimelineBar heightClass="h-5" />
        </div>
      )}
    </div>
  )
}

/**
 * The zoomed waveform under the fixed playhead, at one height whatever the window or the loops,
 * so a taller window grows the surface around it instead. `children` sit over it as
 * siblings, so a press on them never reaches its scrub, tap, pinch, or handle drag.
 */
export function PracticeWaveformSlot({
  timeline,
  loops,
  size,
  slotRef,
  pinch,
  pinches,
  shown,
  blocked,
  onLoopMenu,
  children,
}: Pick<PracticeCore, 'timeline' | 'loops' | 'size' | 'pinch' | 'pinches'> & {
  slotRef: PracticeCore['setSlot']
  shown: ShownPeaks | null
  blocked?: boolean
  /** A long press or right-click landed on loop `id`, at `at` in the window. */
  onLoopMenu?: (id: string, at: { x: number; y: number }) => void
  children?: ReactNode
}) {
  return (
    <div data-waveform-slot className="relative shrink-0" style={{ height: WAVEFORM_SLOT_PX }}>
      <div
        ref={slotRef}
        inert={blocked}
        className={`absolute inset-0 ${unusableWhen(blocked)}`}
        style={
          {
            '--practice-detail-height': `${Math.max(0, size.height - RULER_PX)}px`,
          } as CSSProperties
        }
        {...pinch}
      >
        {timeline.pxPerS ? (
          <div className="absolute inset-0">
            <PracticeWaveform
              shown={shown}
              loops={loops.waveformLoops}
              selected={loops.selected}
              pxPerS={timeline.pxPerS}
              widthPx={size.width}
              bounds={timeline.bounds}
              playhead={timeline.playhead}
              renamingId={loops.renamingId}
              onTap={loops.onTap}
              onRenameStart={loops.startRename}
              onRenameCommit={loops.commitRename}
              onRenameCancel={loops.endRename}
              onDraft={loops.onDraft}
              onCommit={loops.onCommit}
              onLoopMenu={onLoopMenu}
              pinches={pinches}
              scrubRef={timeline.scrub}
            />
          </div>
        ) : (
          // Until the recording's length is known there is no scale, only a plain bar.
          <div
            data-practice-waveform
            data-timeline-bar
            className="absolute inset-0 flex flex-col justify-center"
          >
            <TimelineBar heightClass="practice-detail" />
          </div>
        )}
      </div>
      {children}
    </div>
  )
}

/** The recording as one plain bar, for a stretch with no length to scale yet. */
function TimelineBar({ heightClass }: { heightClass: string }) {
  return (
    <Waveform
      size="strip"
      peaks={null}
      lengthMs={0}
      positionMs={0}
      heightClass={heightClass}
      decorative
    />
  )
}
