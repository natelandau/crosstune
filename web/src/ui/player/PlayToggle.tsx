import { IconButton } from '../IconButton'
import { TransportMark } from '../rowGlyphs'

/**
 * A small play and pause in one place, so the control under the finger never moves. `stops`
 * shows stop in place of pause, for a player that cannot pause.
 */
export function PlayToggle({
  playing,
  stops = false,
  label,
  isDisabled,
  onPress,
  'aria-keyshortcuts': keyShortcuts,
}: {
  playing: boolean
  stops?: boolean
  label: string
  isDisabled: boolean
  onPress: () => void
  'aria-keyshortcuts'?: string
}) {
  return (
    <IconButton
      glyph={
        <TransportMark shape={playing ? (stops ? 'stop' : 'pause') : 'play'} className="size-4" />
      }
      label={label}
      isDisabled={isDisabled}
      onPress={onPress}
      aria-keyshortcuts={keyShortcuts}
    />
  )
}
