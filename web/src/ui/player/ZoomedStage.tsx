import {
  useLayoutEffect,
  useRef,
  useState,
  type ComponentProps,
  type ReactNode,
  type Ref,
} from 'react'
import { formatDuration, formatPreciseDuration } from '../../text/format'
import type { Moving } from '../moving'
import type { ShownPeaks } from './peaks'
import { ZoomedWaveform } from './ZoomedWaveform'

/** A stretch of the recording tinted in a loop color on the zoomed view. */
export interface StageBand {
  id: string
  /** On the trimmed timeline. */
  startMs: number
  endMs: number
  /** The loop color slot. */
  color: number
  /** `faded` steps back behind a selected band; `outlined` is the selected band itself. */
  look?: 'faded' | 'outlined'
}

/** Tick spacings the ruler picks from, in ms. */
const TICK_STEPS = [100, 200, 500, 1000, 2000, 5000, 10_000, 15_000, 30_000, 60_000, 120_000]
/** The least room a ruler label gets. */
const MIN_TICK_PX = 56

/** The x of a trimmed time on a sliding track. */
const trackX = (ms: number, pxPerS: number) => (ms / 1000) * pxPerS

/** Slides `track` so `startMs` sits at the left edge, on whole device pixels so hairlines stay sharp. */
function slide(track: HTMLElement | null, startMs: number, pxPerS: number) {
  if (!track) return
  const scale = window.devicePixelRatio || 1
  track.style.transform = `translateX(${Math.round(-trackX(startMs, pxPerS) * scale) / scale}px)`
}

/**
 * The zoomed view every editor scrubs: the recording at one scale with `startMs` at its left
 * edge, loop-colored bands over it, a fixed center line, and a slider over the whole of it for
 * the keyboard and screen readers. Pass the slider's name, values, and keys in `slider`, the
 * scrub's pointer handlers and the element's ref in the root props, the handles that drag
 * edges in `handles`, and anything else drawn over the bars as children. The bands and the
 * ruler follow `startMs` outside React.
 */
export function ZoomedStage({
  shown,
  startMs,
  pxPerS,
  lengthMs,
  heightClass,
  bands,
  ruler,
  slider,
  handles,
  children,
  ...root
}: {
  shown: ShownPeaks | null
  /** The view's left edge on the trimmed timeline. */
  startMs: Moving<number>
  /** Null until the view has a width to scale to, which leaves the stage blank. */
  pxPerS: number | null
  lengthMs: number
  /** The bars' height, in place of the zoomed waveform's own. */
  heightClass?: string
  bands: readonly StageBand[]
  /** A time ruler above the bars, laid out across a view `widthPx` wide. */
  ruler?: { widthPx: number }
  slider: ComponentProps<'div'> & { ref?: Ref<HTMLDivElement> }
  handles?: ReactNode
  children?: ReactNode
} & ComponentProps<'div'> & { ref?: Ref<HTMLDivElement> }) {
  const track = useRef<HTMLDivElement>(null)
  useLayoutEffect(() => {
    if (pxPerS === null) return
    const place = () => slide(track.current, startMs.get(), pxPerS)
    place()
    return startMs.subscribe(place)
  }, [startMs, pxPerS])

  const { className: sliderClass = '', ...sliderProps } = slider
  return (
    <div {...root}>
      {ruler && pxPerS !== null ? (
        <Ruler startMs={startMs} pxPerS={pxPerS} lengthMs={lengthMs} widthPx={ruler.widthPx} />
      ) : null}
      <div className="relative">
        {pxPerS !== null ? (
          <ZoomedWaveform
            shown={shown}
            startMs={startMs}
            pxPerS={pxPerS}
            lengthMs={lengthMs}
            heightClass={heightClass}
          />
        ) : (
          <div className={heightClass ?? 'h-28'} />
        )}
        <div aria-hidden="true" className="pointer-events-none absolute inset-0 overflow-hidden">
          <div ref={track} className="absolute inset-y-0 left-0">
            {pxPerS !== null &&
              bands.map((band) => (
                <div
                  key={band.id}
                  data-band={band.id}
                  data-color={band.color}
                  data-selected={band.look === 'outlined' || undefined}
                  className={`loop-color absolute inset-y-0 bg-(--loop-tint) ${band.look === 'faded' ? 'opacity-50' : ''}`}
                  style={{
                    left: trackX(band.startMs, pxPerS),
                    width: trackX(band.endMs - band.startMs, pxPerS),
                  }}
                >
                  {band.look === 'outlined' && (
                    <>
                      <div className="absolute inset-x-0 top-0 h-1.5 bg-(--loop)" />
                      <div className="absolute inset-x-0 bottom-0 h-1.5 bg-(--loop)" />
                    </>
                  )}
                </div>
              ))}
          </div>
        </div>
        <div
          role="slider"
          aria-valuemin={0}
          aria-valuemax={lengthMs}
          className={`absolute inset-0 rounded-md outline-offset-0 ${sliderClass}`}
          {...sliderProps}
        />
        {children}
        <div
          aria-hidden="true"
          data-playhead
          className="bg-playhead pointer-events-none absolute inset-y-0 left-1/2 w-0.5 -translate-x-1/2"
        />
        {pxPerS !== null ? handles : null}
      </div>
    </div>
  )
}

/**
 * Time marks above the zoomed view, laid out a view's width either side of where the view was
 * when they were last laid out, so the ruler slides a half view either way before it needs
 * laying out again.
 */
function Ruler({
  startMs,
  pxPerS,
  lengthMs,
  widthPx,
}: {
  startMs: Moving<number>
  pxPerS: number
  lengthMs: number
  widthPx: number
}) {
  const track = useRef<HTMLDivElement>(null)
  const spanMs = (widthPx / pxPerS) * 1000
  const centerMs = () => startMs.get() + spanMs / 2
  const [anchorMs, setAnchorMs] = useState(centerMs)
  useLayoutEffect(() => {
    const place = () => {
      slide(track.current, startMs.get(), pxPerS)
      const center = startMs.get() + spanMs / 2
      if (Math.abs(center - anchorMs) > spanMs / 2) setAnchorMs(center)
    }
    place()
    return startMs.subscribe(place)
  }, [startMs, pxPerS, spanMs, anchorMs])

  const step = TICK_STEPS.find((ms) => (ms / 1000) * pxPerS >= MIN_TICK_PX) ?? 300_000
  const ticks: number[] = []
  const lastTick = Math.min(anchorMs + spanMs, lengthMs)
  for (
    let t = Math.max(0, Math.ceil((anchorMs - spanMs) / step) * step);
    t <= lastTick;
    t += step
  ) {
    ticks.push(t)
  }
  return (
    <div aria-hidden="true" className="t-caption relative h-4 overflow-hidden tabular-nums">
      <div ref={track} className="absolute inset-y-0 left-0">
        {ticks.map((t) => (
          <span
            key={t}
            data-tick
            className="border-text-secondary text-secondary absolute top-0 border-l pl-1 leading-4 whitespace-nowrap"
            style={{ left: trackX(t, pxPerS) }}
          >
            {step < 1000 ? formatPreciseDuration(t) : formatDuration(t)}
          </span>
        ))}
      </div>
    </div>
  )
}
