import { useLayoutEffect, useState, type RefObject } from 'react'

/**
 * Report whether the element's children fit side by side across its width, `gapPx` apart, so a
 * drawing lays them in a row while they fit and stacks them when they would not. The children
 * must keep their own width in both layouts. The first measurement arrives before paint.
 */
export function useFitsInRow(ref: RefObject<HTMLElement | null>, gapPx: number): boolean {
  const [fits, setFits] = useState(true)
  useLayoutEffect(() => {
    const element = ref.current
    if (!element) return
    const children = [...element.children].filter((child) => child instanceof HTMLElement)
    const measure = () => {
      const needed =
        children.reduce((sum, child) => sum + child.offsetWidth, 0) +
        gapPx * Math.max(0, children.length - 1)
      setFits(needed <= element.clientWidth)
    }
    measure()
    const observer = new ResizeObserver(measure)
    observer.observe(element)
    for (const child of children) observer.observe(child)
    return () => observer.disconnect()
  }, [ref, gapPx])
  return fits
}
