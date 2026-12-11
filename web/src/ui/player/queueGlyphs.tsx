import { NextTuneGlyph, PreviousTuneGlyph, RepeatGlyph, ShuffleGlyph } from './glyphs'

/** The glyph of a list control that steps to the previous or next tune, at its control size. */
export function TuneStepGlyph({ direction }: { direction: 'previous' | 'next' }) {
  return direction === 'previous' ? (
    <PreviousTuneGlyph className="size-6" />
  ) : (
    <NextTuneGlyph className="size-6" />
  )
}

/**
 * A toggle's control size: `large44` for a 44-point button, `regular` for a bar's
 * control-size button, which leaves room under the glyph for its on dot.
 */
type ToggleGlyphSize = 'regular' | 'large44'

const TOGGLE_GLYPH_CLASS: Record<ToggleGlyphSize, string> = {
  regular: 'size-5',
  large44: 'size-6',
}

/** The glyph of a list's Shuffle toggle, at its control size. */
export function ShuffleToggleGlyph({ size }: { size: ToggleGlyphSize }) {
  return <ShuffleGlyph className={TOGGLE_GLYPH_CLASS[size]} />
}

/** The glyph of a list's Repeat toggle for its `mode`, at its control size. */
export function RepeatToggleGlyph({
  mode,
  size,
}: {
  mode: 'off' | 'list' | 'one'
  size: ToggleGlyphSize
}) {
  return <RepeatGlyph mode={mode} className={TOGGLE_GLYPH_CLASS[size]} />
}
