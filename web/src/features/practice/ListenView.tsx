import {
  AnimatePresence,
  motion,
  useIsPresent,
  useReducedMotion,
  type Variants,
} from 'motion/react'
import { useMemo, type ReactNode } from 'react'
import { clamp } from '../../math'
import { LEAVES_FIRST_ENTERS_LAST, REDUCED_FADE } from '../../theme/motion'
import type { Moving } from '../../ui/moving'
import { LoopMarkRow, type MarkedLoop } from '../../ui/player/LoopMarkRow'
import type { ShownPeaks } from '../../ui/player/peaks'
import { PlayerLayout } from '../../ui/player/PlayerLayout'
import { Waveform } from '../../ui/player/Waveform'
import { unusableWhen } from '../../ui/unusable'
import { REPEAT_LOOP, STOP_REPEATING_MARK } from '../player/transportCopy'
import { PlayerTimes } from '../../ui/player/PlayerTimes'
import type { PracticeBlock } from './practiceAvailability'
import { WAVEFORM_LABEL } from './practiceCopy'
import { RepeatingLine } from './RepeatingLine'
import type { PracticeTimeline } from './usePracticeTimeline'

/** The loops Listen marks under the scrubber, on the trimmed timeline. */
export interface ListenLoops {
  marks: readonly MarkedLoop[]
  repeating: MarkedLoop | null
  /** Whether the Repeating line names the repeating loop; false while a list leads playback. */
  showsRepeatingLine: boolean
  /** A loop to repeat, or null to play the whole recording. */
  onRepeat: (id: string | null) => void
  /** The Repeating line's button stops the loop, and with it the line that held focus. */
  onStopFromLine: () => void
}

const markName = (name: string, repeating: boolean) =>
  repeating ? STOP_REPEATING_MARK(name) : REPEAT_LOOP(name)

/** Listen fades out at once as loop mode comes, and back in once loop mode's rows have gone. */
const LISTEN_MOTION: Variants = {
  hidden: { opacity: 0, transition: LEAVES_FIRST_ENTERS_LAST.hidden },
  shown: { opacity: 1, transition: LEAVES_FIRST_ENTERS_LAST.shown },
}

/**
 * The recording page's player: the whole recording as the scrubber with a mark for each loop,
 * the elapsed time and time left, the line naming a repeating loop, the transport, and the
 * tools.
 * `loopEditing`, while the Loops tool has it open, takes the place of the scrubber, the times,
 * and the Repeating line, and the two move into each other. The transport and the tools stay
 * where they are and keep focus.
 */
export function ListenView({
  timeline,
  shown,
  blocked,
  transport,
  tools,
  loops,
  loopEditing,
}: {
  timeline: PracticeTimeline
  shown: ShownPeaks | null
  /** Why the recording cannot play yet, which the times give way to. */
  blocked: PracticeBlock | undefined
  transport: ReactNode
  tools: ReactNode
  loops: ListenLoops
  loopEditing: ReactNode | null
}) {
  const isBlocked = blocked !== undefined
  const { repeating } = loops
  const editing = loopEditing !== null
  const reduced = useReducedMotion() ?? false
  return (
    <PlayerLayout
      mode={editing ? 'loops' : 'listen'}
      stage={
        // One cell for both views, so the one leaving overlaps the one coming.
        <div className="grid flex-1 grid-cols-[minmax(0,1fr)] *:[grid-area:1/1]">
          <AnimatePresence initial={false}>
            {editing ? (
              <StageView key="loops">{loopEditing}</StageView>
            ) : (
              <StageView key="listen" variants={reduced ? REDUCED_FADE : LISTEN_MOTION}>
                <div className="flex flex-col">
                  <Scrubber
                    timeline={timeline}
                    shown={shown}
                    disabled={isBlocked}
                    repeating={repeating}
                  />
                  <div inert={isBlocked} className={unusableWhen(isBlocked)}>
                    <LoopMarkRow
                      loops={loops.marks}
                      lengthMs={timeline.lengthMs}
                      selectedId={repeating?.id ?? null}
                      onSelect={loops.onRepeat}
                      markName={markName}
                    />
                  </div>
                </div>
                {isBlocked ? (
                  <p className="t-secondary text-secondary m-0 text-center">{blocked}</p>
                ) : (
                  <PlayerTimes
                    playhead={timeline.playhead}
                    lengthMs={timeline.lengthMs}
                    className="t-caption t-num text-secondary flex justify-between"
                  />
                )}
                {/* Keeps the line's room while nothing repeats, so a loop starting moves nothing. */}
                <div
                  data-player-repeating
                  className="flex min-h-(--size-regular) items-center justify-center"
                >
                  {repeating && loops.showsRepeatingLine ? (
                    <div inert={isBlocked} className={`max-w-full ${unusableWhen(isBlocked)}`}>
                      <RepeatingLine
                        name={repeating.name}
                        color={repeating.color}
                        onStop={loops.onStopFromLine}
                      />
                    </div>
                  ) : null}
                </div>
              </StageView>
            )}
          </AnimatePresence>
        </div>
      }
      transport={transport}
      tools={tools}
    />
  )
}

/**
 * One view of the stage, which animates in and out under `AnimatePresence`. Its parts animate
 * by the same `hidden` and `shown` names. A view on its way out takes no input and is hidden
 * from assistive tech, so only the view that stays can be used.
 */
function StageView({ variants, children }: { variants?: Variants; children: ReactNode }) {
  const isPresent = useIsPresent()
  return (
    <motion.div
      variants={variants}
      initial="hidden"
      animate="shown"
      exit="hidden"
      inert={!isPresent}
      aria-hidden={isPresent ? undefined : true}
      className="flex min-w-0 flex-col gap-3"
    >
      {children}
    </motion.div>
  )
}

/**
 * The whole trimmed recording, which seeks; a plain bar while it has no peaks. The repeating
 * loop's part takes its loop's tint.
 */
function Scrubber({
  timeline,
  shown,
  disabled,
  repeating,
}: {
  timeline: PracticeTimeline
  shown: ShownPeaks | null
  disabled: boolean
  repeating: MarkedLoop | null
}) {
  const { playhead, lengthMs } = timeline
  // Held to the recording: a seek past an end lands there.
  const position = useMemo<Moving<number>>(
    () => ({ get: () => clamp(playhead.get(), 0, lengthMs), subscribe: playhead.subscribe }),
    [playhead, lengthMs],
  )
  const percentOf = (ms: number) => (lengthMs > 0 ? (ms / lengthMs) * 100 : 0)
  return (
    // Isolated so the tint sits behind the bars and above the page.
    <div className="relative isolate">
      {repeating && (
        <div
          aria-hidden
          data-color={repeating.color}
          className="loop-color absolute inset-y-0 -z-10 rounded-md bg-(--loop-tint)"
          style={{
            left: `${percentOf(repeating.startMs)}%`,
            width: `${percentOf(repeating.endMs - repeating.startMs)}%`,
          }}
        />
      )}
      <Waveform
        size="scrubber"
        peaks={shown?.peaks ?? null}
        loudest={shown?.loudest}
        lengthMs={lengthMs}
        positionMs={position}
        label={WAVEFORM_LABEL}
        disabled={disabled || lengthMs === 0}
        onSeek={timeline.seek}
      />
    </div>
  )
}
