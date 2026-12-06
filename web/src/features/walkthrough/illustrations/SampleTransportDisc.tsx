import { TransportMark, type TransportShape } from '../../../ui/rowGlyphs'

/** A drawn recording row's play or pause disc, the filled circle at the row's leading edge. */
export function SampleTransportDisc({ shape }: { shape: TransportShape }) {
  return (
    <span className="bg-accent-fill text-on-accent-fill grid size-9 shrink-0 place-items-center rounded-full">
      <TransportMark shape={shape} className="size-3" />
    </span>
  )
}
