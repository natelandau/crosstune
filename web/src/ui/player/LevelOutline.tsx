import { useEffect, useSyncExternalStore } from 'react'
import type { Moving } from '../moving'
import { useBarCanvas } from './useBarCanvas'

const noSubscribe = () => () => {}
const noOutline = () => null

/**
 * Levels across one axis, mirrored about the middle, filling the box behind whatever sits over
 * it, such as the Isolate panel's range. Redraws on each new outline without a render between.
 */
export function LevelOutline({ source }: { source: Moving<Float32Array | null> | null }) {
  const outline = useSyncExternalStore(source?.subscribe ?? noSubscribe, source?.get ?? noOutline)
  const { canvasRef, begin } = useBarCanvas()
  useEffect(() => {
    const draw = begin()
    if (!draw || !outline || outline.length === 0) return
    const { context, width, height, played } = draw
    const middle = height / 2
    const x = (index: number) => ((index + 0.5) / outline.length) * width
    context.fillStyle = played
    context.beginPath()
    context.moveTo(0, middle)
    outline.forEach((level, index) => context.lineTo(x(index), middle - (level * height) / 2))
    context.lineTo(width, middle)
    for (let index = outline.length - 1; index >= 0; index--) {
      context.lineTo(x(index), middle + (outline[index]! * height) / 2)
    }
    context.closePath()
    context.fill()
  }, [begin, outline])
  return (
    <canvas
      ref={canvasRef}
      aria-hidden="true"
      data-outline={outline ? '' : undefined}
      className="ph-no-capture text-field pointer-events-none absolute inset-0 block size-full"
    />
  )
}
