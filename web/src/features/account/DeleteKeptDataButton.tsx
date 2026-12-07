import { Button } from '../../ui/Button'
import { DELETE, useConfirm } from '../../ui/Confirm'
import type { TrackWork } from '../../ui/useWorking'

/**
 * Use for the Delete button of every screen that removes kept data, so no such screen deletes
 * before the person answers Delete to `confirmTitle` and `confirmMessage`. Cancel deletes nothing.
 */
export function DeleteKeptDataButton({
  label,
  confirmTitle,
  confirmMessage,
  onDelete,
}: {
  label: string
  confirmTitle: string
  confirmMessage: string
  onDelete: () => Promise<unknown>
}) {
  const confirm = useConfirm()
  // Tracked only once answered, so the button shows no spinner while the person decides.
  const deleteIfConfirmed = async (track: TrackWork) => {
    if (await confirm({ title: confirmTitle, message: confirmMessage, action: DELETE })) {
      void track(onDelete())
    }
  }
  return (
    <Button
      label={label}
      variant="destructiveFill"
      showDone={false}
      onPress={(track) => void deleteIfConfirmed(track)}
    />
  )
}
