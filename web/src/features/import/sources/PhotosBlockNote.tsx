import { Button } from '../../../ui/Button'
import { GET_PREMIUM, IMPORT_OFFLINE } from '../importCopy'
import { ImportNote } from '../ImportNote'
import type { PhotoSession } from '../useImport'
import { photosBlockText } from './photosBlockText'

/** Says why photos cannot be read now. Offers Premium only where it would help. */
export function PhotosBlockNote({
  photos: { block, allowance },
  isOffline = false,
  onGetPremium,
}: {
  photos: Pick<PhotoSession, 'block' | 'allowance'>
  /** True to say that there is no connection, before any other reason. */
  isOffline?: boolean
  onGetPremium: () => void
}) {
  return (
    <ImportNote
      text={isOffline ? IMPORT_OFFLINE : photosBlockText({ photosBlock: block, allowance })}
    >
      {!isOffline && block === 'free' && (
        <Button variant="secondary" label={GET_PREMIUM} onPress={onGetPremium} />
      )}
    </ImportNote>
  )
}
