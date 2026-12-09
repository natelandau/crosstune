import { ZoomIn, ZoomOut } from 'lucide-react'
import type { ReactNode } from 'react'
import { Button } from '../Button'
import { IconButton } from '../IconButton'

export const ZOOM_IN = 'Zoom In'
export const ZOOM_OUT = 'Zoom Out'
export const FIT = 'Fit'

/**
 * A detail waveform, `children`, with Zoom out, Fit, and zoom in at its bottom right corner.
 * Every zoomed waveform uses it, so zoom looks and works the same in loop editing, Trim, and
 * Split. The control sits in a band of its own under the waveform, so it never covers a handle
 * or a cut, and outside the element that takes the waveform's drags and pinches.
 */
export function ZoomControl({
  canZoomOut,
  canZoomIn,
  canFit,
  onZoom,
  onFit,
  children,
}: {
  canZoomOut: boolean
  canZoomIn: boolean
  canFit: boolean
  onZoom: (direction: 'in' | 'out') => void
  onFit: () => void
  children: ReactNode
}) {
  return (
    <div className="relative pb-11">
      {children}
      <div
        data-zoom-control
        className="bg-page-translucent absolute right-0 bottom-0 flex items-center rounded-(--radius)"
      >
        <IconButton
          size="large44"
          icon={ZoomOut}
          label={ZOOM_OUT}
          isDisabled={!canZoomOut}
          onPress={() => onZoom('out')}
        />
        <Button label={FIT} isDisabled={!canFit} onPress={onFit} />
        <IconButton
          size="large44"
          icon={ZoomIn}
          label={ZOOM_IN}
          isDisabled={!canZoomIn}
          onPress={() => onZoom('in')}
        />
      </div>
    </div>
  )
}
