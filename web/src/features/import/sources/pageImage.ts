import { prepareImage, type ImageSize, type PreparedImage } from '../../scans/prepareImage'

// The model reads an image at full size up to both limits, and shrinks a larger one itself.
const LONGEST_EDGE = 2576
const SQUARE = 28
const MOST_SQUARES = 4784

const squaresOf = ({ width, height }: ImageSize) =>
  Math.ceil(width / SQUARE) * Math.ceil(height / SQUARE)

/** The largest size, with the same shape, at which a page is within both limits. */
export function pageSize({ width, height }: ImageSize): ImageSize {
  const scaled = (scale: number) => ({
    width: Math.max(1, Math.round(width * scale)),
    height: Math.max(1, Math.round(height * scale)),
  })
  const most = Math.sqrt((MOST_SQUARES * SQUARE ** 2) / (width * height))
  let scale = Math.min(1, LONGEST_EDGE / Math.max(width, height), most)
  // The part squares at the edges count as whole ones, so the area alone can be a little over.
  while (squaresOf(scaled(scale)) > MOST_SQUARES) scale *= 0.995
  return scaled(scale)
}

/** Turn a photo into the JPEG that is sent: upright, within both limits, with no location. */
export function pageImage(file: File): Promise<PreparedImage> {
  return prepareImage(file, pageSize)
}
