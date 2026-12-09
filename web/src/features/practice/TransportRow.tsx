import { Transport } from '../../ui/player/Transport'
import { PAUSE, PLAY, REPEAT_LOOP } from '../player/transportCopy'
import { QueueControls } from '../player/QueueControls'

/**
 * Listen's transport: skip back, play and pause, and skip forward. The list's controls follow
 * while a list plays the recording, since the page is then the only player, with no dock or bar.
 *
 * While the audio loads the transport is aria-disabled rather than disabled, so a list moving
 * on can put focus straight onto the new view's control, and it never drops to Close or the
 * page in the meantime.
 */
export function TransportRow({
  playing,
  repeatName,
  disabled,
  onTogglePlay,
  onSkip,
  recordingId,
}: {
  playing: boolean
  /** The selected loop's name while paused, which the play button's name says it repeats. */
  repeatName: string | null
  disabled: boolean
  onTogglePlay: () => void
  /** Moves the playhead by `deltaMs`. */
  onSkip: (deltaMs: number) => void
  /** The recording practice shows. */
  recordingId: string
}) {
  return (
    <>
      <Transport
        sides="skip15"
        onSkip={onSkip}
        playing={playing}
        playLabel={playing ? PAUSE : repeatName ? REPEAT_LOOP(repeatName) : PLAY}
        disabled={disabled}
        disabledStaysFocusable
        onTogglePlay={onTogglePlay}
      />
      <QueueControls tone="practice" recordingId={recordingId} />
    </>
  )
}
