import { useMemo } from 'react'
import { useStampedDensity, type Density } from '../platform/density'

/** `--target` as `density` sets it on the root. */
const targetPx = (_density: Density) =>
  parseFloat(getComputedStyle(document.documentElement).getPropertyValue('--target')) || 0

/** The touch target the input device asks for, from the `--target` the density sets. */
export function useMinTargetPx(): number {
  const density = useStampedDensity()
  return useMemo(() => targetPx(density), [density])
}
