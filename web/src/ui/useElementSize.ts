import { useLayoutEffect, useState, type RefObject } from 'react'

/**
 * The element's client size, zero until it is first measured, kept current as it resizes. The
 * first measurement lands before paint, so a layout chosen from it never shows the wrong one.
 */
export function useElementSize(ref: RefObject<HTMLElement | null>): {
  width: number
  height: number
} {
  const [size, setSize] = useState({ width: 0, height: 0 })
  useLayoutEffect(() => {
    const element = ref.current
    if (!element) return
    const measure = () =>
      setSize((prev) =>
        prev.width === element.clientWidth && prev.height === element.clientHeight
          ? prev
          : { width: element.clientWidth, height: element.clientHeight },
      )
    measure()
    const observer = new ResizeObserver(measure)
    observer.observe(element)
    return () => observer.disconnect()
  }, [ref])
  return size
}

/**
 * The last length above zero, for a layout that must come back as it was. An element measures
 * zero while it is hidden, and for a moment after it shows again.
 */
export function useShownLength(length: number): number {
  const [shown, setShown] = useState(length)
  if (length > 0 && length !== shown) setShown(length)
  return length > 0 ? length : shown
}

/**
 * Runs `measure` after any of `elements` resizes and after a web font swaps in, for a layout
 * chosen from measured text, which a font swap changes without resizing anything watched. Call
 * it from a layout effect after measuring once, and return what it returns to stop watching.
 */
export function watchLayout(elements: readonly Element[], measure: () => void): () => void {
  const observer = new ResizeObserver(measure)
  for (const element of elements) observer.observe(element)
  let live = true
  document.fonts.addEventListener('loadingdone', measure)
  void document.fonts.ready.then(() => {
    if (live) measure()
  })
  return () => {
    live = false
    observer.disconnect()
    document.fonts.removeEventListener('loadingdone', measure)
  }
}
