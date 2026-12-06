import { GLYPH_BOX, TransportMark } from '../../../ui/rowGlyphs'

/**
 * A sample link or recording drawn as a tune page's media row draws one: the play glyph in the
 * accent, the title over its second line, and the length. A filled glyph marks the musician's
 * own recording.
 */
export function SampleMediaRow({
  title,
  detail,
  length,
  isFilled = false,
}: {
  title: string
  detail: string
  length: string
  isFilled?: boolean
}) {
  return (
    <div className="flex items-center gap-2.5">
      <span
        className={`grid ${GLYPH_BOX} place-items-center rounded-full border-[1.5px] ${isFilled ? 'border-accent-fill bg-accent-fill text-on-accent-fill' : 'border-accent text-accent'}`}
      >
        <TransportMark shape="play" className="size-2.5" />
      </span>
      <span className="flex min-w-0 flex-1 flex-col gap-0.5">
        <span className="t-secondary text-primary truncate font-semibold">{title}</span>
        <span className="t-caption text-secondary truncate">{detail}</span>
      </span>
      <span className="t-caption text-secondary t-num shrink-0">{length}</span>
    </div>
  )
}
