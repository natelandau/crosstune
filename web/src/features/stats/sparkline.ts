/** A sparkline's stroke and the filled area under it, as SVG path data. */
export interface SparklinePath {
  line: string
  area: string
}

function format(n: number): string {
  return String(Math.round(n * 100) / 100)
}

/**
 * Tangents for Fritsch-Carlson monotone cubic interpolation over evenly spaced points, so the
 * curve never overshoots a local high or low: it stays between 0 and the highest value.
 */
function monotoneTangents(ys: readonly number[], step: number): number[] {
  const count = ys.length
  const secants = ys.slice(1).map((y, i) => (y - ys[i]!) / step)
  const tangents = ys.map((_, i) => {
    if (i === 0) return secants[0]!
    if (i === count - 1) return secants[count - 2]!
    const before = secants[i - 1]!
    const after = secants[i]!
    return before * after <= 0 ? 0 : (before + after) / 2
  })
  for (let i = 0; i < count - 1; i++) {
    const secant = secants[i]!
    if (secant === 0) {
      tangents[i] = 0
      tangents[i + 1] = 0
      continue
    }
    const alpha = tangents[i]! / secant
    const beta = tangents[i + 1]! / secant
    const length = Math.hypot(alpha, beta)
    if (length > 3) {
      const scale = 3 / length
      tangents[i] = scale * alpha * secant
      tangents[i + 1] = scale * beta * secant
    }
  }
  return tangents
}

/**
 * A smooth curve through `values`, spread evenly across `width`, with 0 on the bottom edge and
 * the highest value on the top edge, and the area under it closed along the bottom. Draw a
 * stat tile's sparkline with it. All zeros give a flat line on the bottom edge; one value gives
 * a flat line across the width.
 */
export function monotonePath(
  values: readonly number[],
  width: number,
  height: number,
): SparklinePath {
  if (values.length === 0) return { line: '', area: '' }
  const max = Math.max(...values)
  const ys = values.map((value) => (max > 0 ? height - (value / max) * height : height))
  const close = `L${format(width)},${format(height)}L0,${format(height)}Z`
  if (ys.length === 1) {
    const line = `M0,${format(ys[0]!)}L${format(width)},${format(ys[0]!)}`
    return { line, area: `${line}${close}` }
  }
  const step = width / (ys.length - 1)
  const tangents = monotoneTangents(ys, step)
  let line = `M0,${format(ys[0]!)}`
  for (let i = 0; i < ys.length - 1; i++) {
    const x0 = i * step
    const x1 = (i + 1) * step
    const third = step / 3
    line +=
      `C${format(x0 + third)},${format(ys[i]! + tangents[i]! * third)}` +
      ` ${format(x1 - third)},${format(ys[i + 1]! - tangents[i + 1]! * third)}` +
      ` ${format(x1)},${format(ys[i + 1]!)}`
  }
  return { line, area: `${line}${close}` }
}
