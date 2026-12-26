import { animate, motion, useMotionValue, useReducedMotionConfig, type PanInfo } from 'motion/react'
import {
  useEffect,
  useId,
  useLayoutEffect,
  useRef,
  useState,
  type ReactNode,
  type Ref,
} from 'react'
import type { PlaceOfRecordings } from '../../../domain/recordingPlaces'
import { clamp } from '../../../math'
import { SPRING } from '../../../theme/motion'
import { HeadingLevelContext } from '../../../ui/headingLevel'
import type { ListSort } from '../../../ui/ListHeader'
import { PanelHandle } from '../../../ui/PanelHandle'
import { releaseTarget } from '../../../ui/sheetGeometry'
import { useLatest } from '../../../ui/useLatest'
import { EXPAND_PLACE_PANEL } from '../recordingsCopy'
import { PlaceHeader } from './PlaceHeader'

/** How far, in points, the panel rises as it opens. */
const RISE_PT = 48

/**
 * An open place's recordings, in a panel over the map's foot. It has two heights: low, which
 * leaves the pin in view, and tall. A press or a drag on its handle changes them, and a drag down
 * past the low one closes it. It opens tall where the low one has no room for a row, and turns low
 * once it has, unless the musician has changed it. The map beside it stays in use, so it is no
 * dialog.
 */
export function PlacePanel({
  ref,
  titleRef,
  rowsRef,
  place,
  openings,
  heights,
  bottom,
  sort,
  onClose,
  children,
}: {
  ref: Ref<HTMLElement>
  titleRef: Ref<HTMLHeadingElement>
  /** On the box that scrolls the rows. */
  rowsRef: Ref<HTMLDivElement>
  place: PlaceOfRecordings
  /** Counts the places the musician has opened. A place that only changes its key adds none. */
  openings: number
  heights: { low: number; tall: number }
  /** How far above the foot of its parent the panel ends, in points. */
  bottom: number
  sort?: ListSort
  onClose: () => void
  children: ReactNode
}) {
  const titleId = useId()
  const reduceMotion = useReducedMotionConfig() ?? false
  const [isTall, setIsTall] = useState(false)
  // The height that shows a row, while the panel is tall only for want of it.
  const [heightForRow, setHeightForRow] = useState<number | null>(null)
  const { low, tall } = heights
  if (heightForRow !== null && low >= heightForRow) {
    setHeightForRow(null)
    setIsTall(false)
  }
  const chooseTall = (next: boolean) => {
    setHeightForRow(null)
    setIsTall(next)
  }
  const target = isTall ? tall : low
  const height = useMotionValue(target)
  const top = useRef<HTMLDivElement>(null)
  const list = useRef<HTMLDivElement>(null)
  const lowRef = useLatest(low)
  const isTallRef = useLatest(isTall)
  const heightForRowRef = useLatest(heightForRow)
  useLayoutEffect(() => {
    const content = list.current
    const head = top.current
    if (!content || !head) return
    // The rows draw after the panel does. Decided once for each opening, so a panel the
    // musician makes low stays low, also when its place gets a name.
    let isDecided = false
    const observer = new ResizeObserver(() => {
      const row = content.querySelector('[role="row"]')
      if (!row) return
      const rowEnd = row.getBoundingClientRect().bottom - content.getBoundingClientRect().top
      const needed = head.offsetHeight + rowEnd
      if (heightForRowRef.current !== null) setHeightForRow(needed)
      if (isDecided) return
      isDecided = true
      if (needed <= lowRef.current || isTallRef.current) return
      setHeightForRow(needed)
      setIsTall(true)
    })
    observer.observe(content)
    return () => observer.disconnect()
  }, [openings, lowRef, isTallRef, heightForRowRef])

  const dragStart = useRef(0)
  // The finger is still on the handle as a drag ends, which React Aria reads as a press.
  const hasDragged = useRef(false)

  const settle = (to: number) => {
    if (reduceMotion) height.jump(to)
    else void animate(height, to, SPRING)
  }
  useEffect(() => {
    if (reduceMotion) {
      height.jump(target)
      return
    }
    const motion = animate(height, target, SPRING)
    return () => motion.stop()
  }, [height, target, reduceMotion])

  const onPan = (_: unknown, { offset }: PanInfo) => {
    height.set(clamp(dragStart.current - offset.y, 0, tall))
  }
  const onPanEnd = (_: unknown, { velocity }: PanInfo) => {
    // As distances below the tall height, the way a sheet counts them.
    const at = releaseTarget(tall - height.get(), velocity.y, [0, tall - low, tall])
    if (at === tall) {
      onClose()
      return
    }
    chooseTall(at === 0)
    settle(tall - at)
  }

  return (
    <motion.section
      ref={ref}
      aria-labelledby={titleId}
      className="bg-page absolute inset-x-2 flex flex-col overflow-hidden rounded-(--radius) shadow-(--shadow-float)"
      style={{ height, bottom }}
      initial={reduceMotion ? false : { y: RISE_PT, opacity: 0 }}
      animate={{ y: 0, opacity: 1 }}
      exit={reduceMotion ? undefined : { y: RISE_PT, opacity: 0 }}
      transition={SPRING}
    >
      <HeadingLevelContext value={1}>
        <motion.div
          ref={top}
          className="border-border shrink-0 touch-none border-b select-none"
          onPointerDownCapture={() => {
            hasDragged.current = false
          }}
          onPanStart={() => {
            hasDragged.current = true
            height.stop()
            dragStart.current = height.get()
          }}
          onPan={onPan}
          onPanEnd={onPanEnd}
        >
          <div className="flex justify-center">
            <PanelHandle
              label={EXPAND_PLACE_PANEL}
              isExpanded={isTall}
              onPress={({ pointerType }) => {
                const isPointer = pointerType !== 'keyboard' && pointerType !== 'virtual'
                if (!isPointer || !hasDragged.current) chooseTall(!isTall)
              }}
            />
          </div>
          <PlaceHeader
            place={place}
            sort={sort}
            onClose={onClose}
            titleId={titleId}
            titleRef={titleRef}
          />
        </motion.div>
      </HeadingLevelContext>
      <HeadingLevelContext value={2}>
        {/* With scroll anchoring, a panel hidden by a pushed page comes back at another row. */}
        <div
          ref={rowsRef}
          className="min-h-0 flex-1 overflow-y-auto overscroll-contain px-4 pb-4 [overflow-anchor:none]"
        >
          <div ref={list}>{children}</div>
        </div>
      </HeadingLevelContext>
    </motion.section>
  )
}
