import { Plus } from 'lucide-react'
import { Capsule } from '../../ui/Capsule'
import { ADD_TO_LIST } from '../lists/listPickerCopy'
import type { TuneListMembership } from './useTuneScreen'

/**
 * The lists a tune is in, as outlined capsules that open each list, then a dashed one that adds
 * it to another.
 */
export function TuneLists({
  inLists,
  onAddToList,
}: {
  inLists: TuneListMembership[]
  onAddToList: () => void
}) {
  return (
    <ul className="flex flex-wrap items-center gap-2">
      {inLists.map((list) => (
        <li key={list.id}>
          <Capsule label={list.name} to={`/lists/${list.id}`} outline="solid" />
        </li>
      ))}
      <li>
        <Capsule label={ADD_TO_LIST} onPress={onAddToList} outline="dashed">
          <Plus className="size-4" aria-hidden />
          {ADD_TO_LIST}
        </Capsule>
      </li>
    </ul>
  )
}
