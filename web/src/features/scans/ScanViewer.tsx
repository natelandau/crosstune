import { ArrowLeft, ArrowRight, Contrast, Ellipsis, Share, Trash2, X } from 'lucide-react'
import { AnimatePresence } from 'motion/react'
import { useState } from 'react'
import { deleteScanName, INVERT, MOVE_EARLIER, MOVE_LATER, scanCount } from './scanCopy'
import type { ScanViewOrigin } from './scanViewLog'
import { useScanViewer } from './useScanViewer'
import { CLOSE, DELETE } from '../../ui/confirmCopy'
import { Button } from '../../ui/Button'
import { FullScreenCover } from '../../ui/FullScreenCover'
import { IconButton } from '../../ui/IconButton'
import { useConfirm } from '../../ui/Confirm'
import { ErrorLine } from '../../ui/ErrorLine'
import { Menu, type MenuEntry } from '../../ui/Menu'
import { MORE_ACTIONS } from '../../ui/menuCopy'
import { SHARE } from '../recordings/export/exportCopy'
import { ScanPages } from './ScanPages'

interface Shown {
  tuneId: string
  startIndex: number
  origin: ScanViewOrigin
  /** The `ZoomOrigin` the viewer zooms out of and back into. */
  zoomName?: string
}

/**
 * A tune's scans over the whole window, one at a time, for reading at a jam. The screen stays
 * awake while it shows, and each look is logged under `origin`. Escape closes it and focus
 * returns to the control that opened it. It closes itself once the tune's last scan is gone.
 */
export function ScanViewer({
  tuneId,
  startIndex,
  origin,
  zoomName,
  isOpen,
  onOpenChange,
  onClosed,
  now,
}: Shown & {
  isOpen: boolean
  onOpenChange: (open: boolean) => void
  /** Runs once the viewer has faded out and left the page. */
  onClosed?: () => void
  /** The clock views and taps are timed on. */
  now?: () => number
}) {
  // What it opened on, held through the fade out, since a caller may clear the tune as it
  // closes.
  const [shown, setShown] = useState<Shown>({ tuneId, startIndex, origin, zoomName })
  if (
    isOpen &&
    (shown.tuneId !== tuneId ||
      shown.startIndex !== startIndex ||
      shown.zoomName !== zoomName ||
      shown.origin.context !== origin.context ||
      shown.origin.listId !== origin.listId)
  ) {
    setShown({ tuneId, startIndex, origin, zoomName })
  }
  return (
    <AnimatePresence onExitComplete={onClosed}>
      {isOpen && (
        <ViewerSurface
          key={shown.tuneId}
          {...shown}
          now={now}
          onClose={() => onOpenChange(false)}
        />
      )}
    </AnimatePresence>
  )
}

function ViewerSurface({
  tuneId,
  startIndex,
  origin,
  zoomName,
  now = Date.now,
  onClose,
}: Shown & { now?: () => number; onClose: () => void }) {
  const confirm = useConfirm()
  const viewer = useScanViewer({ tuneId, startIndex, origin, now, confirm, onClose })
  const { name, count, index, ready, invert, error, share } = viewer
  const items: MenuEntry[] = [
    {
      id: 'move-earlier',
      label: MOVE_EARLIER,
      icon: ArrowLeft,
      disabled: index === 0,
      onAction: () => viewer.move(-1),
    },
    {
      id: 'move-later',
      label: MOVE_LATER,
      icon: ArrowRight,
      disabled: index >= count - 1,
      onAction: () => viewer.move(1),
    },
    ...(share ? [{ id: 'share', label: SHARE, icon: Share, onAction: () => void share() }] : []),
  ]
  return (
    <FullScreenCover label={name} onClose={viewer.close} zoomName={zoomName}>
      <header className="flex items-center gap-1 px-2 pt-[max(0.5rem,env(safe-area-inset-top))] pb-2">
        <div className="min-w-0 flex-1 px-2">
          <p className="t-heading t-num">{count > 0 ? scanCount(index, count) : ''}</p>
          {viewer.status && <p className="t-secondary text-secondary">{viewer.status}</p>}
        </div>
        <IconButton
          icon={Contrast}
          label={INVERT}
          variant="toggle"
          isSelected={invert}
          onChange={viewer.setInvert}
        />
        <Menu
          label={MORE_ACTIONS}
          trigger={<IconButton icon={Ellipsis} label={MORE_ACTIONS} isDisabled={count === 0} />}
          items={items}
          destructive={[
            { id: 'delete', label: DELETE, icon: Trash2, onAction: () => viewer.remove() },
          ]}
        />
        <IconButton icon={X} label={CLOSE} onPress={viewer.close} />
      </header>
      <ErrorLine error={error} place="bar" />
      {ready && (
        <ScanPages
          viewer={viewer}
          brokenAction={(at) => (
            <Button
              variant="destructive"
              label={DELETE}
              name={deleteScanName(at)}
              // The scan leaving the viewer confirms it.
              showDone={false}
              onPress={(track) => viewer.remove(at, track)}
            />
          )}
        />
      )}
      <p role="status" className="sr-only">
        {viewer.announcement}
      </p>
    </FullScreenCover>
  )
}
