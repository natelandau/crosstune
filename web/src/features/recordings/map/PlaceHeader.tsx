import { X } from 'lucide-react'
import type { Ref } from 'react'
import type { PlaceOfRecordings } from '../../../domain/recordingPlaces'
import { CLOSE } from '../../../ui/confirmCopy'
import { useSubheadingLevel } from '../../../ui/headingLevel'
import { IconButton } from '../../../ui/IconButton'
import { ListHeader, type ListSort } from '../../../ui/ListHeader'
import { countRecordings } from '../../../text/format'
import { placeName } from '../../stats/copy'

/** The name of an open place, its address, how many recordings it has, and its close button. */
export function PlaceHeader({
  place,
  sort,
  onClose,
  titleId,
  titleRef,
}: {
  place: PlaceOfRecordings
  /** The sort of the place's rows, where its header offers one. */
  sort?: ListSort
  onClose: () => void
  titleId: string
  titleRef: Ref<HTMLHeadingElement>
}) {
  const Heading = `h${useSubheadingLevel()}` as const
  const name = placeName(place)
  const count = countRecordings(place.recordingIds.length)
  return (
    <div>
      <div className={`flex items-start gap-2 ps-4 pe-2 ${sort ? '' : 'pb-2'}`}>
        <div className="min-w-0 flex-1 break-words">
          <Heading ref={titleRef} id={titleId} className="ph-no-capture t-heading">
            {name}
          </Heading>
          {place.address !== null && place.address !== name && (
            <p className="ph-no-capture t-secondary text-secondary">{place.address}</p>
          )}
          {!sort && <p className="t-secondary t-num text-secondary">{count}</p>}
        </div>
        <IconButton icon={X} label={CLOSE} onPress={onClose} />
      </div>
      {sort && <ListHeader count={count} sort={sort} />}
    </div>
  )
}
