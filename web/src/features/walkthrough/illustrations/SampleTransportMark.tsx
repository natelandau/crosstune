import { TransportMark, type TransportShape } from '../../../ui/rowGlyphs'

/** A drawn transport's play or pause mark, bare, with no ring or disc. */
export function SampleTransportMark({ shape }: { shape: TransportShape }) {
  return (
    <span className="text-primary grid size-9 shrink-0 place-items-center">
      <TransportMark shape={shape} className="size-5" />
    </span>
  )
}
