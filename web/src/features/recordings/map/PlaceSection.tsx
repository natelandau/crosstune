import { useId, type ReactNode, type Ref } from 'react'
import type { PlaceOfRecordings } from '../../../domain/recordingPlaces'
import { HeadingLevelContext } from '../../../ui/headingLevel'
import type { ListSort } from '../../../ui/ListHeader'
import { PlaceHeader } from './PlaceHeader'

/** An open place's recordings in the list's column, where they take the list's place. */
export function PlaceSection({
  ref,
  titleRef,
  place,
  sort,
  onClose,
  children,
}: {
  ref: Ref<HTMLElement>
  titleRef: Ref<HTMLHeadingElement>
  place: PlaceOfRecordings
  /** Left out, the header has none, and a line parts it from the rows. */
  sort?: ListSort
  onClose: () => void
  children: ReactNode
}) {
  const titleId = useId()
  return (
    <section ref={ref} aria-labelledby={titleId} className="pt-2">
      <div className={sort ? undefined : 'border-border border-b'}>
        <PlaceHeader
          place={place}
          sort={sort}
          onClose={onClose}
          titleId={titleId}
          titleRef={titleRef}
        />
      </div>
      <HeadingLevelContext value={2}>
        <div className="px-4 pb-4">{children}</div>
      </HeadingLevelContext>
    </section>
  )
}
