/** The drawn map's own coordinate space, which fills the view and crops what overflows. */
export const MAP_CANVAS = { width: 334, height: 150 }

/** Where the pin stands in the drawing: where the main road crosses the side streets. */
const PIN_POINT = { x: 155, y: 68 }

/**
 * Where the pin stands in a map `width` by `height`, which the drawing fills centered, as an
 * image set to cover would draw.
 */
export function mapPinPoint(width: number, height: number): { x: number; y: number } {
  const scale = Math.max(width / MAP_CANVAS.width, height / MAP_CANVAS.height)
  return {
    x: (width - MAP_CANVAS.width * scale) / 2 + PIN_POINT.x * scale,
    y: (height - MAP_CANVAS.height * scale) / 2 + PIN_POINT.y * scale,
  }
}
