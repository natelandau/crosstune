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

/** The channels, 0 to 255, and alpha of an rgb(), rgba(), or color(srgb ...) background. */
function backgroundParts(color: string): [number, number, number, number] {
  const srgb = /^color\(srgb ([^)]*)\)$/.exec(color.trim())?.[1]
  if (srgb === undefined) return parts(color)
  const [r, g, b, alpha = 1] = srgb
    .split(/[\s/]+/)
    .filter(Boolean)
    .map(Number)
  return [r! * 255, g! * 255, b! * 255, alpha]
}

/**
 * The color an element is drawn over: the first opaque surface under it, with every translucent
 * background between laid on top, such as the tint of an icon's square. Use it for a glyph on a
 * tint, which `paintedBackground` reads straight through.
 */
export function backgroundUnder(element: Element): string {
  // Innermost first: each layer sits on the backgrounds of the elements around it.
  const layers: [number, number, number, number][] = []
  let base = parts(getComputedStyle(document.body).backgroundColor)
  for (let node = element.parentElement; node; node = node.parentElement) {
    const own = backgroundParts(getComputedStyle(node).backgroundColor)
    if (own[3] === 1) {
      base = own
      break
    }
    layers.push(own)
  }
  const [r, g, b] = layers.reduceRight(([ur, ug, ub], [lr, lg, lb, alpha]) => {
    const mix = (over: number, under: number) => over * alpha + under * (1 - alpha)
    return [mix(lr, ur), mix(lg, ug), mix(lb, ub), 1]
  }, base)
  return `rgb(${r}, ${g}, ${b})`
}
