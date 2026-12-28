import { ChevronLeft, ChevronRight } from 'lucide-react'
import { useState } from 'react'
import type { PagePosition } from '../../../api/types'
import { IconButton } from '../../../ui/IconButton'
import { LINE_AS_WRITTEN, NEXT_PAGE, pageOfText, photoPageName, PREVIOUS_PAGE } from '../importCopy'
import { cropArea } from '../sources/cropArea'
import type { PageImage, PhotoPage } from '../sources/usePhotoPages'

/** The photos that the tunes were read from, one at a time, to check the tunes against. */
export function PagePhotos({
  pages,
  isOverTunes,
}: {
  pages: readonly PhotoPage[]
  /** True to leave room for the tunes under the photo. */
  isOverTunes: boolean
}) {
  const [index, setIndex] = useState(0)
  const image = pages[index]?.image
  if (!image) return null
  return (
    <div className="flex flex-col items-center gap-2">
      <img
        src={image.url}
        alt={photoPageName(index)}
        className={`max-w-full rounded-(--radius) object-contain ${isOverTunes ? 'max-h-[40vh]' : 'max-h-[60vh]'}`}
      />
      {pages.length > 1 && (
        <div className="flex items-center gap-2">
          <IconButton
            icon={ChevronLeft}
            label={PREVIOUS_PAGE}
            aria-disabled={index === 0}
            onPress={() => setIndex(index - 1)}
          />
          <p role="status" className="t-secondary t-num text-secondary">
            {pageOfText(index, pages.length)}
          </p>
          <IconButton
            icon={ChevronRight}
            label={NEXT_PAGE}
            aria-disabled={index === pages.length - 1}
            onPress={() => setIndex(index + 1)}
          />
        </div>
      )}
    </div>
  )
}

/** The line of a photo that a tune was read from. Nothing for a position that is not on it. */
export function LineCrop({
  image: { url, width, height },
  position,
}: {
  image: PageImage
  position: PagePosition
}) {
  const area = cropArea(position)
  if (!area) return null
  const shown = { width: area.right - area.left, height: area.bottom - area.top }
  return (
    <span
      role="img"
      aria-label={LINE_AS_WRITTEN}
      className="relative my-1 block w-full max-w-md overflow-hidden rounded-(--radius-inner)"
      style={{ aspectRatio: (shown.width * width) / (shown.height * height) }}
    >
      <img
        src={url}
        alt=""
        loading="lazy"
        decoding="async"
        className="absolute max-w-none"
        style={{
          width: `${100 / shown.width}%`,
          left: `${(-area.left / shown.width) * 100}%`,
          top: `${(-area.top / shown.height) * 100}%`,
        }}
      />
    </span>
  )
}
