import { Ring, TransportMark } from '../../../ui/rowGlyphs'

/**
 * A sample link or recording drawn as a tune page's media row draws one: the play glyph in an
 * accent ring, the title over its second line, and the length.
 */
export function SampleMediaRow({
  title,
  detail,
  length,
}: {
  title: string
  detail: string
  length: string
}) {
  return (
    <div className="flex items-center gap-2.5">
      <Ring className="text-accent">
        <TransportMark shape="play" className="size-2.5" />
      </Ring>
      <span className="flex min-w-0 flex-1 flex-col gap-0.5">
        <span className="t-secondary text-primary truncate font-semibold">{title}</span>
        <span className="t-caption text-secondary truncate">{detail}</span>
      </span>
      <span className="t-caption text-secondary t-num shrink-0">{length}</span>
    </div>
  )
}
