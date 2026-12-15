import { useMemo, useRef, useState, type RefObject } from 'react'
import { useElementSize } from '../../ui/useElementSize'
import type { PlaybackEngine } from '../player/playbackEngine'
import { useZoomGestures } from './useZoomGestures'
import type { RecordingView } from '../recordings/useRecordings'
import { WAVEFORM_LABEL } from './practiceCopy'
import { usePracticeLoops, type PracticeLoops } from './usePracticeLoops'
import { usePracticeTimeline, type PracticeTimeline } from './usePracticeTimeline'

/** Practice's timeline and loops, with the elements the view hangs them on. */
export interface PracticeCore {
  /** On the view's root, which the focus fallbacks search. */
  content: RefObject<HTMLDivElement | null>
  /**
   * Set on the waveform's slot, whose measured size sets the scale. A callback, since loop
   * editing mounts the slot after this hook first runs.
   */
  setSlot: (element: HTMLDivElement | null) => void
  size: { width: number; height: number }
  timeline: PracticeTimeline
  loops: PracticeLoops
  /** Counts pinches, so a loop drag that gave way to one writes nothing. */
  pinches: RefObject<number>
  /** The pinch and wheel zoom handlers, spread on the slot. */
  pinch: ReturnType<typeof useZoomGestures>
  focusWaveform: () => void
}

/**
 * The timeline, loops, and zoom gestures every practice view shares. The timeline and loops
 * hooks set state while rendering, so they live together here. `focusAdrift` says whether focus
 * sits on practice's own container rather than a control, where a closed name field leaves it.
 */
export function usePracticeCore({
  view,
  engine,
  onError,
  focusAdrift,
}: {
  view: RecordingView
  engine: PlaybackEngine
  onError: (message: string | null) => void
  focusAdrift: (focused: Element) => boolean
}): PracticeCore {
  // The zoom is a scale only: the playhead is always the view's center.
  const [slotElement, setSlot] = useState<HTMLDivElement | null>(null)
  // A new object each time the slot mounts, so the size and the gestures attach to it then.
  const slot = useMemo(() => ({ current: slotElement }), [slotElement])
  const size = useElementSize(slot)
  const timeline = usePracticeTimeline({ view, engine, size })

  const content = useRef<HTMLDivElement>(null)
  // Not the one in a view on its way out, which is inert while it fades.
  const focusWaveform = () =>
    content.current
      ?.querySelector<HTMLElement>(`[role="slider"][aria-label="${WAVEFORM_LABEL}"]:not([inert] *)`)
      ?.focus()
  const loops = usePracticeLoops({
    view,
    timeline,
    announce: timeline.announce,
    onError,
    // A Delete key in Listen opens loop editing in the same press, so the waveform to focus is
    // the detail one, which mounts with that update rather than the scrubber it replaces.
    onRemoved: () => requestAnimationFrame(focusWaveform),
    // Focus a closed name field left on nothing goes back to the loop's name tab.
    onRenameEnd: (id) =>
      requestAnimationFrame(() => {
        const focused = document.activeElement
        if (focused && focused !== document.body && !focusAdrift(focused)) return
        content.current
          ?.querySelector<HTMLElement>(`button[data-name-tab="${CSS.escape(id)}"]`)
          ?.focus()
      }),
  })

  const pinches = useRef(0)
  const pinch = useZoomGestures(slot, (action) => timeline.pinchZoom(action.factor), {
    onFirstPointer: () => {},
    onPinchStart: () => {
      pinches.current += 1
    },
    onPinchEnd: timeline.endPinch,
  })

  return { content, setSlot, size, timeline, loops, pinches, pinch, focusWaveform }
}

/** What `PracticeWaveformSlot` takes from the core, its slot ref under the name the prop uses. */
export function slotProps(core: PracticeCore) {
  return {
    timeline: core.timeline,
    loops: core.loops,
    size: core.size,
    slotRef: core.setSlot,
    pinch: core.pinch,
    pinches: core.pinches,
  }
}
