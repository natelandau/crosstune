/**
 * What a glyph actually reads at: the color it paints, the surface under it, and the WCAG
 * contrast between the two. A test that asserts a ratio rather than a token catches a tint
 * that is legible in one palette and lost in the other.
 */

/**
 * The channels of an rgb() or rgba() color. Anything else throws rather than measuring a
 * number nobody can trust: a stylesheet is free to hand back oklch() or a color() function,
 * and a ratio computed from the digits in one of those would be a false pass.
 */
function parts(color: string): [number, number, number, number] {
  const inside = /^rgba?\(([^)]*)\)$/.exec(color.trim())?.[1]
  const values =
    inside === undefined || inside.includes('%')
      ? []
      : inside
          .split(/[\s,/]+/)
          .filter(Boolean)
          .map(Number)
  if (values.length < 3 || values.length > 4 || values.some((value) => !Number.isFinite(value))) {
    throw new Error(`contrast: ${color} is not an rgb() or rgba() color`)
  }
  const [r, g, b, alpha = 1] = values as [number, number, number, number?]
  return [r, g, b, alpha]
}

function linear(value: number): number {
  const channel = value / 255
  return channel <= 0.03928 ? channel / 12.92 : ((channel + 0.055) / 1.055) ** 2.4
}

function luminance(r: number, g: number, b: number): number {
  return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
}

/** The color a glyph paints, with the element's own opacity folded into its alpha. */
export function glyphColor(element: Element): string {
  const style = getComputedStyle(element)
  const [r, g, b, alpha] = parts(style.color)
  return `rgba(${r}, ${g}, ${b}, ${alpha * Number(style.opacity)})`
}

/** The first opaque surface under an element. */
export function paintedBackground(element: Element): string {
  let node: Element | null = element
  while (node) {
    const own = getComputedStyle(node).backgroundColor
    if (parts(own)[3] === 1) return own
    node = node.parentElement
  }
  return getComputedStyle(document.body).backgroundColor
}

/** The WCAG relative luminance of an opaque rgb() color. */
export function relativeLuminance(color: string): number {
  const [r, g, b] = parts(color)
  return luminance(r, g, b)
}

/** The WCAG ratio between a foreground, composited over the background where it is translucent. */
export function contrastRatio(foreground: string, background: string): number {
  const [fr, fg, fb, alpha] = parts(foreground)
  const [br, bg, bb] = parts(background)
  const over = luminance(
    fr * alpha + br * (1 - alpha),
    fg * alpha + bg * (1 - alpha),
    fb * alpha + bb * (1 - alpha),
  )
  const under = luminance(br, bg, bb)
  return (Math.max(over, under) + 0.05) / (Math.min(over, under) + 0.05)
}

/** A translucent color(srgb ...) tint, such as a color-mix, laid over an opaque background. */
export function compositeOver(tint: string, background: string): string {
  const [r, g, b, alpha = 1] = (/color\(srgb ([^)]*)\)/.exec(tint)?.[1] ?? '')
    .split(/[\s/]+/)
    .map(Number)
  const [br, bg, bb] = background.match(/[\d.]+/g)!.map(Number)
  const mix = (top: number, under: number) => Math.round(top * 255 * alpha + under * (1 - alpha))
  return `rgb(${mix(r!, br!)}, ${mix(g!, bg!)}, ${mix(b!, bb!)})`
}

/** Lays a translucent rgb() or rgba() color, at `opacity`, over an opaque one. */
function layerOver(color: string, opacity: number, under: string): string {
  const [r, g, b, alpha] = parts(color)
  const [ur, ug, ub] = parts(under)
  const top = alpha * opacity
  const mix = (over: number, base: number) => over * top + base * (1 - top)
  return `rgb(${mix(r, ur)}, ${mix(g, ug)}, ${mix(b, ub)})`
}

/**
 * The color an element is drawn over: the first opaque surface under it, with every translucent
 * layer between laid on top. A layer is an ancestor's own background, or an absolutely placed
 * element before the element's branch, such as a tint under an icon. Use it for a glyph on a
 * tint, which `paintedBackground` reads straight through.
 */
export function backgroundUnder(element: Element): string {
  // Innermost first: an ancestor's placed layers sit on its own background.
  const layers: { color: string; opacity: number }[] = []
  let base = getComputedStyle(document.body).backgroundColor
  let branch = element
  for (let node = element.parentElement; node; branch = node, node = node.parentElement) {
    const placed = [...node.children].slice(0, [...node.children].indexOf(branch))
    for (const layer of placed.reverse()) {
      const style = getComputedStyle(layer)
      if (style.position === 'absolute') {
        layers.push({ color: style.backgroundColor, opacity: Number(style.opacity) })
      }
    }
    const own = getComputedStyle(node).backgroundColor
    if (parts(own)[3] === 1) {
      base = own
      break
    }
    layers.push({ color: own, opacity: 1 })
  }
  return layers.reduceRight((under, layer) => layerOver(layer.color, layer.opacity, under), base)
}
