import type { CSSProperties } from 'react'
import { pitchClass, restingKeyColors } from './keyColor'

/** A key's own colors, or the neutral field for text that names no pitch. */
function keyTileColors(keyName: string): CSSProperties {
  const { background, text } = restingKeyColors(pitchClass(keyName))
  return { background, color: text }
}

/** The page tile's size and corners, for a control that frames the tile or stands in for it. */
export const PAGE_KEY_TILE_SHAPE = 'size-16 rounded-2xl'

const SIZE = {
  /** The tune page's tile, beside the title. */
  page: PAGE_KEY_TILE_SHAPE,
  /** A tile beside a line of text, such as a link to the tune. */
  inline: 'h-7 min-w-7 px-1 rounded-(--radius-item)',
}

/**
 * A tune's key as a tile in the key's colors, so a tune reads the same wherever its key shows.
 * Only the page size names the mode. Pass `keyName` only for a tune that has a key. The face
 * draws no control: a pressable tile wraps it.
 */
export function KeyTileFace({
  keyName,
  mode,
  size,
}: {
  keyName: string
  mode?: string
  size: keyof typeof SIZE
}) {
  return (
    <span
      style={keyTileColors(keyName)}
      className={`flex shrink-0 flex-col items-center justify-center ${SIZE[size]}`}
    >
      {size === 'page' ? (
        <>
          <span className="text-[1.625rem] leading-none font-bold tracking-tight">{keyName}</span>
          {mode && <span className="t-caption font-medium">{mode}</span>}
        </>
      ) : (
        <span className="t-caption font-bold">{keyName}</span>
      )}
    </span>
  )
}
