import type { CSSProperties } from 'react'
import { keyColor, pitchClass, restingKeyColors } from './keyColor'

const BASE =
  'inline-flex shrink-0 items-center rounded-full bg-(--pill-bg) text-(--pill-text) tabular-nums'
// Matches a Capsule's height and label size. A pill is not a control, so a control that wraps one owns
// the hit area.
const FULL = 'min-h-(--size-compact) px-3 t-secondary'
const COMPACT = 'h-[22px] px-2 t-caption in-[html[data-density=pointer]]:h-[18px]'

function pillColors(
  pitch: number | null,
  chosen: boolean,
  flood: boolean,
  quiet: boolean,
): CSSProperties {
  if (quiet)
    return { '--pill-bg': 'transparent', '--pill-text': 'var(--text-secondary)' } as CSSProperties
  const rest = restingKeyColors(pitch)
  const on =
    pitch === null
      ? { background: 'var(--accent-fill)', text: 'var(--on-accent-fill)' }
      : {
          background: keyColor(pitch, 'selected-background'),
          text: keyColor(pitch, 'selected-text'),
        }
  // A flooding pill keeps its resting background; its bubbles carry the chosen color over it.
  return {
    '--pill-bg': chosen && !flood ? on.background : rest.background,
    '--pill-fill': on.background,
    '--pill-text': chosen ? on.text : rest.text,
  } as CSSProperties
}

/**
 * A musical key as a colored pill. The hue comes from the key's pitch class, so one key looks
 * the same everywhere and two spellings of one pitch look alike. Text that is not a pitch
 * class keeps the pill on the neutral fill rather than borrowing a hue.
 */
export function KeyPill({
  value,
  chosen = false,
  compact = false,
  suffix = '',
  plain = false,
  flood = false,
  quiet = false,
}: {
  value: string
  chosen?: boolean
  /** Sits in a row of metadata rather than showing on its own as a control. */
  compact?: boolean
  /** Text after the key, such as a mode abbreviation. The hue still comes from the key alone. */
  suffix?: string
  /** Text that is not a key, such as a grid's Any, which never takes a key's hue. */
  plain?: boolean
  /** Floods in the chosen color from the edges when chosen, for a pill the musician picks. */
  flood?: boolean
  /**
   * An outline and secondary text with no fill or hue, for a key that should not draw the eye.
   * Overrides `chosen` and `flood`.
   */
  quiet?: boolean
}) {
  const text = value.trim()
  if (!text) return null
  const pitch = plain ? null : pitchClass(text)
  return (
    <span
      className={`${BASE} ${compact ? COMPACT : FULL} ${flood ? 'key-flood' : ''} ${quiet ? 'border border-(--border)' : ''}`}
      style={pillColors(pitch, chosen, flood, quiet)}
      data-pitch={pitch === null ? undefined : pitch}
      data-chosen={chosen ? '' : undefined}
    >
      {flood && (
        <>
          <span aria-hidden className="flood-blob" />
          <span aria-hidden className="flood-blob" />
          <span aria-hidden className="flood-blob" />
          <span aria-hidden className="flood-blob" />
          <span aria-hidden className="flood-blob" />
        </>
      )}
      {text}
      {suffix}
    </span>
  )
}
