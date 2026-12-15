import {
  useEffect,
  useLayoutEffect,
  useMemo,
  useRef,
  useSyncExternalStore,
  type KeyboardEvent,
  type PointerEvent,
} from 'react'
import { clamp } from '../../math'
import { capturePointer, dragAxis } from '../../platform/pointer'
import { formatDuration } from '../../text/format'
import type { Moving } from '../moving'
import { barLevels, type Peaks } from './peaks'
import { BAR_CANVAS_CLASS, useBarCanvas } from './useBarCanvas'
import { useReducedMotion } from '../../platform/motion'
import { useLatest } from '../useLatest'
import {
  BAR_GAP,
  BAR_STEP,
  BAR_WIDTH,
  barCount,
  createLevels,
  eachBar,
  MIN_BAR,
  pushLevel,
  type WaveformLevels,
} from './waveformBars'

export const SEEK_LABEL = 'Position'

/** `0:58 of 3:00`, the playhead's place on the trimmed timeline. */
export function POSITION_TEXT(ms: number, lengthMs: number): string {
  return `${formatDuration(ms)} of ${formatDuration(lengthMs)}`
}

const KEY_STEP_MS = 5000

const PEAK_HEIGHT_CLASS = { scrubber: 'h-24', strip: 'h-12' } as const

// The scrubber's playhead carries a knob at its top; the thin strip's is a line alone.
const PLAYHEAD_CLASS = {
  scrubber:
    'absolute -inset-y-1 w-0.5 -translate-x-1/2 before:absolute before:-top-1 before:left-1/2 before:size-3 before:-translate-x-1/2 before:rounded-full before:bg-playhead',
  strip: 'absolute inset-y-0 w-0.5 -translate-x-1/2',
} as const

// The live bars take the record color off the canvas, so they follow the palette in either theme.
const LIVE_CANVAS_CLASS = 'ph-no-capture block w-full text-record'

const still = () => () => {}

interface PeakBarsBaseProps {
  /** `scrubber` is the tall whole recording; `strip` the thin one above a detail view. */
  size: keyof typeof PEAK_HEIGHT_CLASS
  peaks: Peaks | null
  /** The value the bars scale to; the largest in `peaks` when left out. */
  loudest?: number
  lengthMs: number
  positionMs: number | Moving<number>
  /** No audio to seek yet. */
  disabled?: boolean
  label?: string
  /** The bars' height, in place of the size's own. */
  heightClass?: string
}

/** A seek slider needs `onSeek`; only a decorative waveform may leave it out. */
type SeekProps =
  | {
      /** Pointer-only, for a waveform whose position another slider already gives the keyboard. */
      decorative: true
      /** `ms` from the start of what the bars show. */
      onSeek?: (ms: number) => void
    }
  | { decorative?: boolean; onSeek: (ms: number) => void }

/** The newest level, from 0 for silence to 1 at full scale. */
export type LevelSource = () => number

interface LiveBarsProps {
  size: 'live'
  /**
   * One level per bar, oldest first, or a source read once per animation frame for the newest
   * level, which enters at the right edge and scrolls the rest left, or under reduced motion
   * updates fixed bars in place.
   */
  levels: readonly number[] | LevelSource
  /** Holds a source's bars still, reading no level, without stopping the frame loop. */
  held?: boolean
  /** The bars' height, in place of the size's own. */
  heightClass?: string
}

type PeakBarsProps = PeakBarsBaseProps & SeekProps

export type WaveformProps = PeakBarsProps | LiveBarsProps

/**
 * Every waveform the app draws over a whole recording or a recording under way. Use `scrubber`
 * or `strip` for a recording's peaks, which is also its seek slider, and `live` for the levels
 * of a recording as it is made. The zoomed view is `ZoomedWaveform`.
 */
export function Waveform(props: WaveformProps) {
  return props.size === 'live' ? <LiveBars {...props} /> : <PeakBars {...props} />
}

/** The levels as bars, the newest at the right edge, in the record color. */
function LiveBars({ levels, held = false, heightClass = 'h-32' }: LiveBarsProps) {
  const { canvasRef, size, begin } = useBarCanvas()
  const reduceMotion = useReducedMotion()
  // A source's levels so far, kept across a redraw for a resize or a theme change.
  const fed = useRef<WaveformLevels | null>(null)
  const paintRef = useLatest((shown: readonly number[]) => {
    const draw = begin()
    if (!draw) return
    const { context, width, height } = draw
    context.fillStyle = draw.played
    eachBar(shown, width, height, (x, y, w, h) => context.fillRect(x, y, w, h))
  })
  const widthRef = useLatest(size.width)
  const heldRef = useLatest(held)

  useEffect(() => {
    paintRef.current(typeof levels === 'function' ? (fed.current?.levels ?? []) : levels)
  }, [begin, levels, paintRef])

  useEffect(() => {
    if (typeof levels !== 'function') return
    const state = createLevels(reduceMotion ? 'fixed' : 'scrolling')
    fed.current = state
    let frame = 0
    const read = () => {
      frame = requestAnimationFrame(read)
      if (heldRef.current) return
      pushLevel(state, levels(), barCount(widthRef.current))
      paintRef.current(state.levels)
    }
    read()
    return () => cancelAnimationFrame(frame)
  }, [levels, reduceMotion, widthRef, heldRef, paintRef])

  return (
    <canvas ref={canvasRef} aria-hidden="true" className={`${LIVE_CANVAS_CLASS} ${heightClass}`} />
  )
}

/**
 * The whole trimmed recording as bars, which is also the scrubber: a tap or a drag seeks, and
 * the part already played is drawn in full color. Without peaks it is one plain bar. A moving
 * `positionMs` also draws the playhead, which follows it without a render, and redraws the bars
 * only as the playhead passes another bar; a fixed one is a still picture with no playhead.
 */
function PeakBars({
  peaks,
  loudest,
  lengthMs,
  positionMs,
  size,
  disabled = false,
  label = SEEK_LABEL,
  heightClass,
  decorative = false,
  onSeek,
}: PeakBarsProps) {
  const { canvasRef, size: canvasSize, begin } = useBarCanvas()
  // Measured as a press starts, so a drag never reads the layout again.
  const pressBox = useRef<DOMRect | null>(null)
  // Where a touch press began while it is not yet known to be a seek or a page scroll.
  const undecidedFrom = useRef<{ x: number; y: number } | null>(null)
  const playheadRef = useRef<HTMLDivElement>(null)

  const count = Math.max(0, Math.floor((canvasSize.width + BAR_GAP) / BAR_STEP))
  const levels = useMemo(
    () => (peaks ? barLevels(peaks.values, count, loudest) : []),
    [peaks, count, loudest],
  )
  const moving = typeof positionMs === 'number' ? null : positionMs
  const nowMs = () => (typeof positionMs === 'number' ? positionMs : positionMs.get())
  // Bars flip color one at a time, so a redraw is due only when another bar has been passed.
  const played = useSyncExternalStore(moving?.subscribe ?? still, () => {
    const playedX = lengthMs > 0 ? (Math.min(nowMs(), lengthMs) / lengthMs) * canvasSize.width : 0
    return peaks ? Math.floor((playedX + BAR_GAP + BAR_WIDTH / 2) / BAR_STEP) : Math.round(playedX)
  })
  // A moving position is spoken to the second, so the slider renders only as that changes.
  const spokenS = useSyncExternalStore((!decorative && moving?.subscribe) || still, () =>
    moving && !decorative ? Math.round(clamp(moving.get(), 0, lengthMs) / 1000) : 0,
  )
  const fixedMs =
    typeof positionMs === 'number' ? positionMs : decorative ? undefined : spokenS * 1000

  useEffect(() => {
    const draw = begin()
    if (!draw) return
    const { context, width, height } = draw
    if (!peaks) {
      const y = (height - MIN_BAR * 2) / 2
      context.fillStyle = draw.unplayed
      context.fillRect(played, y, width - played, MIN_BAR * 2)
      context.fillStyle = draw.played
      context.fillRect(0, y, played, MIN_BAR * 2)
      return
    }
    levels.forEach((level, i) => {
      const bar = Math.max(MIN_BAR, level * height)
      context.fillStyle = i < played ? draw.played : draw.unplayed
      context.fillRect(i * BAR_STEP, (height - bar) / 2, BAR_WIDTH, bar)
    })
  }, [begin, peaks, levels, played])

  // Placed in each move without easing, so it never glides and reduced motion needs nothing more.
  useLayoutEffect(() => {
    if (!moving) return
    const place = () => {
      const line = playheadRef.current
      if (!line) return
      const ms = moving.get()
      line.hidden = !(lengthMs > 0 && ms >= 0 && ms <= lengthMs)
      line.style.left = `${lengthMs > 0 ? (ms / lengthMs) * 100 : 0}%`
    }
    place()
    return moving.subscribe(place)
  }, [moving, lengthMs])

  const clampMs = (ms: number) => clamp(ms, 0, lengthMs)

  const seekTo = (event: PointerEvent<HTMLDivElement>) => {
    const box = pressBox.current
    if (!box || box.width === 0) return
    onSeek?.(clampMs(((event.clientX - box.left) / box.width) * lengthMs))
  }
  const release = () => {
    pressBox.current = null
    undecidedFrom.current = null
  }

  const onKeyDown = (event: KeyboardEvent<HTMLDivElement>) => {
    if (disabled) return
    const target =
      event.key === 'ArrowLeft' || event.key === 'ArrowDown'
        ? nowMs() - KEY_STEP_MS
        : event.key === 'ArrowRight' || event.key === 'ArrowUp'
          ? nowMs() + KEY_STEP_MS
          : event.key === 'Home'
            ? 0
            : event.key === 'End'
              ? lengthMs
              : null
    if (target === null) return
    event.preventDefault()
    onSeek?.(clampMs(target))
  }

  return (
    <div
      role="slider"
      tabIndex={decorative ? -1 : 0}
      aria-hidden={decorative || undefined}
      aria-label={label}
      aria-disabled={disabled || undefined}
      aria-valuemin={0}
      aria-valuemax={lengthMs}
      aria-valuenow={fixedMs}
      aria-valuetext={fixedMs === undefined ? undefined : POSITION_TEXT(fixedMs, lengthMs)}
      // A mostly sideways touch drag seeks and a mostly vertical one scrolls the page, so a
      // waveform never traps a scroll. The browser keeps vertical panning, and sends
      // pointercancel once it scrolls.
      className={`relative rounded-lg outline-offset-2 select-none ${disabled ? 'opacity-50' : onSeek ? 'cursor-pointer touch-pan-y' : ''}`}
      onPointerDown={(event) => {
        if (disabled) return
        pressBox.current = event.currentTarget.getBoundingClientRect()
        capturePointer(event.currentTarget, event.pointerId)
        if (event.pointerType === 'touch') {
          undecidedFrom.current = { x: event.clientX, y: event.clientY }
        } else {
          seekTo(event)
        }
      }}
      onPointerMove={(event) => {
        if (disabled) return
        const from = undecidedFrom.current
        if (from) {
          const axis = dragAxis(event.clientX - from.x, event.clientY - from.y)
          if (axis === null) return
          undecidedFrom.current = null
          if (axis === 'vertical') {
            pressBox.current = null
            return
          }
        }
        seekTo(event)
      }}
      onPointerUp={(event) => {
        // A touch that never moved past the threshold is a tap, which seeks where it landed.
        if (!disabled && undecidedFrom.current) seekTo(event)
        release()
      }}
      onPointerCancel={release}
      onLostPointerCapture={release}
      onKeyDown={onKeyDown}
    >
      <canvas
        ref={canvasRef}
        aria-hidden="true"
        className={`${BAR_CANVAS_CLASS} ${heightClass ?? PEAK_HEIGHT_CLASS[size]}`}
      />
      {moving ? (
        <div
          ref={playheadRef}
          aria-hidden="true"
          data-playhead
          className={`bg-playhead pointer-events-none z-10 ${PLAYHEAD_CLASS[size]}`}
        />
      ) : null}
    </div>
  )
}
