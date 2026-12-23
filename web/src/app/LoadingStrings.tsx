import { useEffect, useRef } from 'react'
import { useReducedMotion } from '../platform/motion'
import { STRING_COUNT, stringVibration } from './stringVibration'

const STRING_WIDTHS = [4, 3.25, 2.5, 2] as const
const STRINGS = Array.from({ length: STRING_COUNT }, (_, string) => string)

const restY = (string: number) => 10 + string * 20

function stringPath(string: number, bend: number): string {
  const y = restY(string)
  return `M4 ${y} Q100 ${(y + bend).toFixed(2)} 196 ${y}`
}

/**
 * Four strings, played one after another while `playing`. A plucked string turns coral, vibrates,
 * and settles. Still under reduced motion. Hidden from assistive technology, so the screen around
 * it says what is loading.
 */
export function LoadingStrings({ playing }: { playing: boolean }) {
  const reduceMotion = useReducedMotion()
  const moves = playing && !reduceMotion
  const svgRef = useRef<SVGSVGElement>(null)
  useEffect(() => {
    const svg = svgRef.current
    if (!moves || svg === null) return
    // Written straight to the page each frame, since a render per frame would slow the app's start.
    const groups = [...svg.querySelectorAll('g')]
    const draw = (levelOf: (string: number) => { level: number; bend: number }) => {
      for (const [string, group] of groups.entries()) {
        const { level, bend } = levelOf(string)
        for (const path of group.children) path.setAttribute('d', stringPath(string, bend))
        group.lastElementChild?.setAttribute('opacity', Math.min(1, level * 1.4).toFixed(3))
      }
    }
    let frame = requestAnimationFrame(function step() {
      const now = Date.now()
      draw((string) => stringVibration(string, now))
      frame = requestAnimationFrame(step)
    })
    return () => {
      cancelAnimationFrame(frame)
      draw(() => ({ level: 0, bend: 0 }))
    }
  }, [moves])
  return (
    <svg
      ref={svgRef}
      viewBox="0 0 200 80"
      fill="none"
      strokeLinecap="round"
      aria-hidden
      focusable="false"
      className="h-20 w-50 shrink-0"
    >
      {STRINGS.map((string) => (
        <g key={string} strokeWidth={STRING_WIDTHS[string]}>
          <path d={stringPath(string, 0)} stroke="var(--brand-secondary)" />
          <path d={stringPath(string, 0)} stroke="var(--brand)" opacity={0} />
        </g>
      ))}
    </svg>
  )
}
