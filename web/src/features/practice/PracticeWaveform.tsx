import {
  useEffect,
  useLayoutEffect,
  useMemo,
  useRef,
  type KeyboardEvent,
  type RefObject,
} from 'react'
import { LOOP_LIMITS } from '../../api/vocabulary'
import { clamp } from '../../math'
import { useLatest } from '../../ui/useLatest'
import { watchLayout } from '../../ui/useElementSize'
import { usePlaybackEngine } from '../player/PlaybackEngineProvider'
import type { ShownPeaks } from '../../ui/player/peaks'
import { POSITION_TEXT } from '../../ui/player/Waveform'
import { ZoomedStage, type StageBand } from '../../ui/player/ZoomedStage'
import { LoopHandle } from './LoopHandle'
import { LOOP_NAME_TAB } from './loopNameTab'
import { placeTarget } from '../../ui/player/loopMarks'
import { useMinTargetPx } from '../../ui/useMinTargetPx'
import { useStampedDensity } from '../../platform/density'
import {
  loopAt,
  roomAround,
  type Bounds,
  type Draft,
  type PlacedLoop,
  type Span,
} from '../../domain/loopModel'
import { WAVEFORM_LABEL, LOOP_NAME } from './practiceCopy'
import type { Moving } from '../../ui/moving'
import type { PlayheadClock } from '../player/playheadClock'
import { msAtX, viewAt, xOfMs, type ZoomedViewSource } from './practiceZoom'
import { revealPanMs } from './useAutoPan'
import { useScrub } from './useScrub'

/** `label` is the stored one, null when unnamed; `name` is what shows, a fallback included. */
export type WaveformLoop = PlacedLoop & { name: string; label: string | null }

export interface SelectedLoop {
  id: string
  name: string
  color: number
  span: Span
}

/** What practice needs of a scrub under way, so its commands act where the playhead shows. */
export interface WaveformScrub {
  /** Stops a momentum scroll under way where it has got to; true when there was one. */
  settleMomentumScroll: () => boolean
  /** Where a scrub or momentum scroll has the playhead (trimmed timeline), else null. */
  shownMs: () => number | null
}

export const ARROW_STEP_MS = 1000
export const ARROW_LARGE_STEP_MS = 5000

/** Half a handle's 44 px target, so a name tab never sits under its loop's start handle. */
const TAB_INSET_PX = 22
/** The name field's width, which it keeps inside the waveform near the right edge. */
const RENAME_FIELD_PX = 160
/**
 * The selected tab's tap area, which `--tap-left` and `--tap-width` place from the tab's left
 * edge. On touch it reaches the target's height, centered on the tab.
 */
const TAB_TAP_AREA =
  "after:absolute after:top-1/2 after:left-(--tap-left) after:w-(--tap-width) after:-translate-y-1/2 after:content-[''] in-data-[density=touch]:after:h-[max(100%,var(--target))]"
/** A loop other than the selected one, so the selected loop stands out. */
const FADED = 'opacity-50'

const KEY_STEPS: Record<string, [number, number]> = {
  ArrowLeft: [-ARROW_STEP_MS, -ARROW_LARGE_STEP_MS],
  ArrowDown: [-ARROW_STEP_MS, -ARROW_LARGE_STEP_MS],
  ArrowRight: [ARROW_STEP_MS, ARROW_LARGE_STEP_MS],
  ArrowUp: [ARROW_STEP_MS, ARROW_LARGE_STEP_MS],
}

/**
 * The recording at one scale, centered on a fixed playhead. A drag scrolls the audio under the
 * playhead, which is the seek; a tap reports where it landed so the caller can pick the loop
 * there. Every loop shows as a tint with a name tab, and the selected loop's edges are handles;
 * while one is selected the others fade. A long press or right-click on a loop asks for its
 * menu.
 * Before the start and after the end the view stays blank rather than clamping.
 *
 * The view follows `playhead` every frame outside React: the bars redraw, the ruler and tints
 * slide on a transform, and the tabs and handles take their place. React renders only when the
 * loops, the selection, the scale, or the stretch of ruler laid out changes.
 */
export function PracticeWaveform({
  shown,
  loops,
  selected,
  pxPerS,
  widthPx,
  bounds,
  playhead,
  renamingId,
  onTap,
  onRenameStart,
  onRenameCommit,
  onRenameCancel,
  onDraft,
  onCommit,
  onLoopMenu,
  pinches,
  scrubRef,
}: {
  shown: ShownPeaks | null
  loops: readonly WaveformLoop[]
  /** The selected loop as shown, a draft ahead of its row included. */
  selected: SelectedLoop | null
  pxPerS: number
  widthPx: number
  /** The trim range on the source timeline. */
  bounds: Bounds
  /** Where the playhead is drawn; a scrub here reports to it. */
  playhead: PlayheadClock
  /** The loop whose name is being edited, if any. */
  renamingId: string | null
  /** `sourceMs` on the source timeline. */
  onTap: (sourceMs: number) => void
  onRenameStart: (id: string) => void
  onRenameCommit: (id: string, label: string) => void
  onRenameCancel: () => void
  onDraft: (draft: Draft | null) => void
  onCommit: (draft: Draft) => void
  /** A long press or right-click landed on loop `id`, at `at` in the window. */
  onLoopMenu?: (id: string, at: { x: number; y: number }) => void
  /** Counts pinches; a press that gave way to one neither seeks nor taps. */
  pinches: RefObject<number>
  /** Filled with this waveform's scrub while it is mounted. */
  scrubRef?: RefObject<WaveformScrub | null>
}) {
  const engine = usePlaybackEngine()
  const touchTargetPx = useMinTargetPx()
  // Only touch widens the tab's tap area past the tab.
  const tabTargetPx = useStampedDensity() === 'touch' ? touchTargetPx : 0
  const surface = useRef<HTMLDivElement>(null)
  const slider = useRef<HTMLDivElement>(null)
  const tabs = useRef(new Map<string, HTMLElement>())
  const trimStartMs = bounds.startMs
  const lengthMs = bounds.endMs - bounds.startMs

  const zoomedView = useMemo<ZoomedViewSource>(
    () => ({
      trimStartMs,
      view: () => viewAt(pxPerS, playhead.ms, widthPx, trimStartMs),
      subscribe: playhead.subscribe,
    }),
    [playhead, pxPerS, widthPx, trimStartMs],
  )
  const viewStart = useMemo<Moving<number>>(
    () => ({ get: () => zoomedView.view().startMs, subscribe: zoomedView.subscribe }),
    [zoomedView],
  )

  /** A tap `x` px from the left edge, on the view as drawn. */
  const tapAt = (x: number) => onTap(Math.round(msAtX(zoomedView.view(), x)))
  /** The loop `x` px from the left edge, as drawn. */
  const loopAtX = (x: number) => loopAt(Math.round(msAtX(zoomedView.view(), x)), shownLoops)
  const menuAt = (x: number, at: { x: number; y: number }) => {
    const hit = loopAtX(x)
    if (!hit || !onLoopMenu) return false
    onLoopMenu(hit.id, at)
    return true
  }
  const { handlers, settleMomentumScroll, shownMs } = useScrub({
    engine,
    position: playhead.live,
    pxPerS,
    lengthMs,
    pinches,
    onShow: playhead.setScrub,
    onTap: (x, target) => {
      const tab = target instanceof Element ? target.closest<HTMLElement>('[data-name-tab]') : null
      if (selected && tab?.dataset.nameTab === selected.id) {
        onRenameStart(selected.id)
        return
      }
      tapAt(x)
    },
    // Outside every loop a hold is left to lift as a tap.
    onLongPress: menuAt,
  })

  useLayoutEffect(() => {
    if (!scrubRef) return
    scrubRef.current = { settleMomentumScroll, shownMs }
    return () => {
      scrubRef.current = null
    }
  }, [scrubRef, settleMomentumScroll, shownMs])

  const seekBy = (deltaMs: number) => engine.seek(clamp(playhead.ms + deltaMs, 0, lengthMs))
  /** Moves the playhead just far enough to bring a handle the keyboard reached into view. */
  const reveal = (sourceMs: number) => {
    const centerMs = playhead.ms
    const by = revealPanMs(sourceMs - trimStartMs - centerMs, (widthPx / 2 / pxPerS) * 1000, pxPerS)
    if (by !== 0) engine.seek(clamp(centerMs + by, 0, lengthMs))
  }

  const onKeyDown = (event: KeyboardEvent<HTMLDivElement>) => {
    const steps = KEY_STEPS[event.key]
    let toMs: number | null = steps ? playhead.ms + steps[event.shiftKey ? 1 : 0] : null
    if (event.key === 'Home') toMs = 0
    if (event.key === 'End') toMs = lengthMs
    if (toMs === null) return
    event.preventDefault()
    settleMomentumScroll()
    engine.seek(clamp(toMs, 0, lengthMs))
  }

  const shownLoops = loops.map((loop) =>
    selected && loop.id === selected.id ? { ...loop, ...selected.span } : loop,
  )
  const fades = (id: string) => selected !== null && id !== selected.id
  const bands: StageBand[] = shownLoops.map((loop) => ({
    id: loop.id,
    startMs: loop.startMs - trimStartMs,
    endMs: loop.endMs - trimStartMs,
    color: loop.color,
    look: fades(loop.id) ? 'faded' : undefined,
  }))
  const room = selected
    ? roomAround(
        selected.span,
        loops.filter((loop) => loop.id !== selected.id),
        bounds,
      )
    : bounds

  /** Puts everything that moves with the playhead where the view now has it. */
  const placeRef = useLatest(() => {
    const view = zoomedView.view()
    const centerMs = playhead.ms
    surface.current?.setAttribute('data-start-ms', String(view.startMs))
    const text = POSITION_TEXT(centerMs, lengthMs)
    const range = slider.current
    // While playing, the slider's value changes only as often as its words do.
    if (range && (!playhead.running || range.getAttribute('aria-valuetext') !== text)) {
      range.setAttribute('aria-valuenow', String(Math.round(centerMs)))
      range.setAttribute('aria-valuetext', text)
    }
    for (const loop of shownLoops) {
      const tab = tabs.current.get(loop.id)
      if (!tab) continue
      const x0 = xOfMs(view, loop.startMs)
      const x1 = xOfMs(view, loop.endMs)
      const off = x1 <= 0 || x0 >= widthPx
      tab.style.display = off ? 'none' : ''
      if (off) continue
      const left = Math.max(0, x0) + TAB_INSET_PX
      if (loop.id === renamingId) {
        tab.style.left = `${Math.max(0, Math.min(left, widthPx - RENAME_FIELD_PX))}px`
      } else {
        const maxWidthPx = Math.max(0, Math.min(widthPx, x1) - TAB_INSET_PX - left)
        tab.style.left = `${left}px`
        tab.style.maxWidth = `${maxWidthPx}px`
        if (loop.id === selected?.id) {
          // The tab shows at its own width up to the room the loop leaves, but never narrower than
          // its padding, so no layout is read here.
          const { namePx, sidesPx } = selectedTab.current
          const shownPx = sidesPx + Math.min(namePx, Math.max(0, maxWidthPx - sidesPx))
          const target = placeTarget(left, shownPx, tabTargetPx, widthPx)
          tab.style.setProperty('--tap-left', `${target.leftPx - left}px`)
          tab.style.setProperty('--tap-width', `${target.widthPx}px`)
        }
      }
    }
  })
  useLayoutEffect(() => placeRef.current())
  useLayoutEffect(() => zoomedView.subscribe(() => placeRef.current()), [zoomedView, placeRef])

  // The selected tab's own width, read only as its name, text size, or font changes.
  const selectedTab = useRef({ namePx: 0, sidesPx: 0 })
  const selectedId = selected?.id ?? null
  const selectedName = shownLoops.find((loop) => loop.id === selectedId)?.name
  useLayoutEffect(() => {
    const tab = selectedId === null ? undefined : tabs.current.get(selectedId)
    if (!tab || selectedId === renamingId) return
    const measure = () => {
      const style = getComputedStyle(tab)
      const sidesPx = [
        style.paddingLeft,
        style.paddingRight,
        style.borderLeftWidth,
        style.borderRightWidth,
      ].reduce((sum, side) => sum + parseFloat(side), 0)
      const namePx = tab.firstElementChild?.scrollWidth ?? 0
      const last = selectedTab.current
      if (namePx === last.namePx && sidesPx === last.sidesPx) return
      selectedTab.current = { namePx, sidesPx }
      placeRef.current()
    }
    measure()
    return watchLayout([tab], measure)
  }, [selectedId, selectedName, renamingId, placeRef])

  const tabRef = (id: string) => (element: HTMLElement | null) => {
    if (element) tabs.current.set(id, element)
    else tabs.current.delete(id)
  }

  return (
    <ZoomedStage
      ref={surface}
      data-practice-waveform
      data-px-per-s={pxPerS}
      className="relative flex touch-none flex-col gap-1 select-none"
      {...handlers}
      onContextMenu={(event) => {
        // A touch hold opens the menu while still down, through the scrub's long press.
        const { pointerType } = event.nativeEvent as PointerEvent
        if (pointerType === 'touch' || pointerType === 'pen') {
          event.preventDefault()
          return
        }
        const x = event.clientX - event.currentTarget.getBoundingClientRect().left
        if (menuAt(x, { x: event.clientX, y: event.clientY })) event.preventDefault()
      }}
      shown={shown}
      startMs={viewStart}
      pxPerS={pxPerS}
      lengthMs={lengthMs}
      heightClass="practice-detail"
      bands={bands}
      ruler={{ widthPx }}
      slider={{
        ref: slider,
        tabIndex: 0,
        'aria-label': WAVEFORM_LABEL,
        className: 'cursor-grab',
        onKeyDown,
      }}
      handles={
        selected
          ? (['start', 'end'] as const).map((edge) => (
              <LoopHandle
                key={`${selected.id}-${edge}`}
                edge={edge}
                id={selected.id}
                name={selected.name}
                color={selected.color}
                span={selected.span}
                zoomedView={zoomedView}
                bounds={room}
                playheadMs={() => trimStartMs + playhead.ms}
                surface={surface}
                onDraft={onDraft}
                onCommit={onCommit}
                onPan={seekBy}
                onReveal={reveal}
                // Like a tap on the waveform, one that lands during a momentum scroll only stops it.
                onTap={(x) => {
                  if (!settleMomentumScroll()) tapAt(x)
                }}
                pinches={pinches}
              />
            ))
          : null
      }
    >
      {shownLoops.map((loop) => {
        if (loop.id === renamingId) {
          return (
            <RenameField
              key={loop.id}
              id={loop.id}
              label={loop.label}
              color={loop.color}
              width={Math.min(RENAME_FIELD_PX, widthPx)}
              fieldRef={tabRef(loop.id)}
              onCommit={onRenameCommit}
              onCancel={onRenameCancel}
            />
          )
        }
        const tabClass = `${LOOP_NAME_TAB} absolute top-0`
        return loop.id === selected?.id ? (
          // Above the handles, so a short loop's tab keeps its whole tap area.
          // eslint-disable-next-line no-restricted-syntax -- Loop name tab drawn on the waveform at the loop position, part of the media timeline
          <button
            key={loop.id}
            ref={tabRef(loop.id)}
            type="button"
            data-name-tab={loop.id}
            data-color={loop.color}
            // The name truncates inside, so the tab's own overflow stays visible for its tap area.
            className={`${tabClass} z-20 overflow-visible! ${TAB_TAP_AREA}`}
            onClick={() => onRenameStart(loop.id)}
          >
            <span className="block truncate">{loop.name}</span>
          </button>
        ) : (
          <span
            key={loop.id}
            ref={tabRef(loop.id)}
            aria-hidden="true"
            data-name-tab={loop.id}
            data-color={loop.color}
            className={`${tabClass} pointer-events-none ${fades(loop.id) ? FADED : ''}`}
          >
            {loop.name}
          </span>
        )
      })}
    </ZoomedStage>
  )
}

/** The name tab as a text field: Enter or leaving it saves, Escape puts the name back. */
function RenameField({
  id,
  label,
  color,
  width,
  fieldRef,
  onCommit,
  onCancel,
}: {
  id: string
  label: string | null
  color: number
  width: number
  /** Takes the field, which practice places as the view moves. */
  fieldRef: (element: HTMLInputElement | null) => void
  onCommit: (id: string, label: string) => void
  onCancel: () => void
}) {
  const input = useRef<HTMLInputElement>(null)
  // Enter and Escape unmount the field, which can blur it again; only the first ending counts.
  const ended = useRef(false)
  useEffect(() => {
    input.current?.focus()
    input.current?.select()
  }, [])
  const end = (text: string | null) => {
    if (ended.current) return
    ended.current = true
    if (text === null) onCancel()
    else onCommit(id, text.trim())
  }
  return (
    <input
      ref={(element) => {
        input.current = element
        fieldRef(element)
      }}
      type="text"
      aria-label={LOOP_NAME}
      defaultValue={label ?? ''}
      maxLength={LOOP_LIMITS.label}
      data-color={color}
      className="loop-color t-secondary bg-page absolute top-0 z-20 h-8 rounded-b-md border border-(--loop) px-2"
      style={{ width }}
      // The field takes its own presses, so selecting text never scrolls the audio.
      onPointerDown={(event) => event.stopPropagation()}
      onKeyDown={(event) => {
        if (event.key === 'Enter') {
          event.preventDefault()
          end(event.currentTarget.value)
        } else if (event.key === 'Escape') {
          event.preventDefault()
          end(null)
        }
      }}
      onBlur={(event) => end(event.currentTarget.value)}
    />
  )
}
