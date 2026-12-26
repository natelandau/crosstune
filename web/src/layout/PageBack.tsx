import { X } from 'lucide-react'
import { useLocation } from 'react-router'
import { useFrame } from '../platform/frame'
import { CLOSE } from '../ui/confirmCopy'
import { IconButton } from '../ui/IconButton'
import { useLeaveTo } from './backHistory'
import { destinationOf } from './destinations'
import { BackLink } from './PaneBar'
import { recordingsViewOf } from './recordingsView'

/**
 * The way back from a tune's or a recording's page, for its pane bar: a `BackLink` to its parent
 * on phone and split. Wide shows the parent beside the page, so it has nothing there unless the
 * page is over the recordings map, where Close returns to its parent.
 */
export function PageBack({ to, label }: { to: string; label: string }) {
  const wide = useFrame() === 'wide'
  const { pathname, search } = useLocation()
  const leave = useLeaveTo()
  const isOverMap =
    wide && destinationOf(pathname) === 'recordings' && recordingsViewOf(search) === 'map'
  if (!isOverMap) return <BackLink to={to} label={label} />
  return <IconButton icon={X} label={CLOSE} onPress={() => leave(to)} />
}
