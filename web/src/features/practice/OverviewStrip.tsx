import { useLayoutEffect, useMemo, useRef, type PointerEvent } from 'react'
import type { ShownPeaks } from '../../ui/player/peaks'
import { Waveform } from '../../ui/player/Waveform'
import { capturePointer } from '../../platform/pointer'
import { clamp } from '../../math'
import type { Moving } from '../../ui/moving'

/** A loop or a piece as a colored band under the whole recording, on the trimmed timeline. */
export interface OverviewBand {
  id: string
  startMs: number
  endMs: number
  color: number
  selected: boolean
  /** A short name drawn above the recording, over the band's middle, such as a piece number. */
  label?: string
}

/**
 * The whole trimmed recording, each band beneath it, a line at each of `marks`, the playhead,
 * and a box around the stretch the waveform shows. A tap moves the playhead there and a drag carries it along.
 * Pointer only: the waveform's own slider is the keyboard's way to the same places. The box
 * follows `playhead` outside React.
 */
export function OverviewStrip({
  shown,
  lengthMs,
  halfSpanMs,
  bands,
  marks = [],
  labeled = false,
  playhead,
  onSeek,
}: {
  shown: ShownPeaks | null
  lengthMs: number
  /** Half the stretch the zoomed waveform shows, which is centered on the playhead. */
  halfSpanMs: number
  bands: readonly OverviewBand[]
  /** Times on the trimmed timeline that a line marks across the recording, such as cuts. */
  marks?: readonly number[]
  /** Keeps a row above the recording for the bands' labels, with or without a band. */
  labeled?: boolean
  /** Where the playhead is drawn, on the trimmed timeline. */
  playhead: Moving<number>
  /** `ms` on the trimmed timeline. */
  onSeek: (ms: number) => void
}) {
  const strip = useRef<HTMLDivElement>(null)
  const press = useRef<number | null>(null)
  const box = useRef<HTMLDivElement>(null)
  const share = (ms: number) => (lengthMs > 0 ? (ms / lengthMs) * 100 : 0)
  // Held to the recording: a scrub pulled past an end is drawn there by the zoomed waveform alone.
  const position = useMemo<Moving<number>>(
    () => ({ get: () => clamp(playhead.get(), 0, lengthMs), subscribe: playhead.subscribe }),
    [playhead, lengthMs],
  )
  useLayoutEffect(() => {
    const percent = (ms: number) => `${lengthMs > 0 ? (ms / lengthMs) * 100 : 0}%`
    const place = () => {
      const ms = position.get()
      if (box.current) {
        box.current.style.left = percent(ms - halfSpanMs)
        box.current.style.width = percent(2 * halfSpanMs)
      }
    }
    place()
    return position.subscribe(place)
  }, [position, halfSpanMs, lengthMs])
  const msPerPx = () => {
    const width = strip.current?.getBoundingClientRect().width ?? 0
    return width > 0 ? lengthMs / width : 0
  }
  const seekTo = (event: PointerEvent<HTMLDivElement>) => {
    const x = event.clientX - (strip.current?.getBoundingClientRect().left ?? 0)
    onSeek(clamp(x * msPerPx(), 0, lengthMs))
  }
  const release = (event: PointerEvent<HTMLDivElement>) => {
    if (press.current === event.pointerId) press.current = null
  }

  const stripElement = (
    <div
      ref={strip}
      aria-hidden="true"
      data-overview
      className="relative cursor-pointer touch-none pb-2 select-none"
      onPointerDown={(event) => {
        if (event.pointerType === 'mouse' && event.button !== 0) return
        capturePointer(event.currentTarget, event.pointerId)
        press.current = event.pointerId
        seekTo(event)
      }}
      onPointerMove={(event) => {
        if (press.current === event.pointerId) seekTo(event)
      }}
      onPointerUp={release}
      onPointerCancel={release}
      onLostPointerCapture={release}
    >
      <Waveform
        size="strip"
        peaks={shown?.peaks ?? null}
        loudest={shown?.loudest}
        lengthMs={lengthMs}
        positionMs={position}
        heightClass="h-5"
        decorative
      />
      {bands.map((band) => (
        <div
          key={band.id}
          data-color={band.color}
          data-selected-loop={band.selected || undefined}
          className={`loop-color pointer-events-none absolute bottom-0 h-1.5 rounded-full bg-(--loop) ${band.selected ? '' : 'opacity-60'}`}
          style={{
            left: `${share(band.startMs)}%`,
            width: `${share(band.endMs - band.startMs)}%`,
          }}
        />
      ))}
      <div
        ref={box}
        data-overview-box
        className="border-accent pointer-events-none absolute top-0 bottom-2 rounded-md border-2"
      />
      {marks.map((ms) => (
        <div
          key={ms}
          aria-hidden="true"
          className="bg-text-primary pointer-events-none absolute top-0 bottom-2 w-0.5 -translate-x-1/2"
          style={{ left: `${share(ms)}%` }}
        />
      ))}
    </div>
  )
  if (!labeled) return stripElement
  return (
    <div className="relative pt-5">
      {stripElement}
      <div aria-hidden="true" className="pointer-events-none absolute inset-x-0 top-0 h-5">
        {bands.map((band) => (
          <span
            key={band.id}
            className="t-caption t-num text-primary absolute top-0 -translate-x-1/2"
            style={{ left: `${share((band.startMs + band.endMs) / 2)}%` }}
          >
            {band.label}
          </span>
        ))}
      </div>
    </div>
  )
}
