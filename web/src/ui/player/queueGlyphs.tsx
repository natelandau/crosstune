import { NextTuneGlyph, PreviousTuneGlyph } from './glyphs'

/** The glyph of a list control that steps to the previous or next tune, at its control size. */
export function TuneStepGlyph({ direction }: { direction: 'previous' | 'next' }) {
  return direction === 'previous' ? (
    <PreviousTuneGlyph className="size-6" />
  ) : (
    <NextTuneGlyph className="size-6" />
  )
}
