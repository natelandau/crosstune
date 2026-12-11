import { IconButton } from '../IconButton'
import { TransportMark } from '../rowGlyphs'

/** A small play and pause in one place, so the control under the finger never moves. */
export function PlayToggle({
  playing,
  label,
  isDisabled,
  onPress,
  'aria-keyshortcuts': keyShortcuts,
}: {
  playing: boolean
  label: string
  isDisabled: boolean
  onPress: () => void
  'aria-keyshortcuts'?: string
}) {
  return (
    <IconButton
      glyph={<TransportMark shape={playing ? 'pause' : 'play'} className="size-4" />}
      label={label}
      isDisabled={isDisabled}
      onPress={onPress}
      aria-keyshortcuts={keyShortcuts}
    />
  )
}
