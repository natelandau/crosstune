import { PITCH_LABEL, SPEED_LABEL } from '../../ui/player/playerToolCopy'
import { X } from 'lucide-react'
import { AnimatePresence, motion } from 'motion/react'
import { DURATION, EASE } from '../../theme/motion'
import { PlayToggle as SmallPlayToggle } from '../../ui/player/PlayToggle'
import { RETRY } from './playerCopy'
import { CLOSE_PLAYER, PAUSE, PLAY, STOP } from './transportCopy'
import type { RecordingTransport } from './useRecordingTransport'
import { Button } from '../../ui/Button'
import { IconButton } from '../../ui/IconButton'

/** What both bars show: the loaded item, how to open its page, and how to close it. */
export interface BarProps {
  title: string
  /** The tune or the source, in secondary under the title on the phone. */
  detail: string | null
  /** The recording's transport; null for a link, which plays in its own embed. */
  transport: RecordingTransport | null
  /** A link's Stop and Play; null for a recording, and while the bar shows why a list stopped. */
  linkPlayback: LinkPlayback | null
  /** Opens the recording's page; null leaves the bar's body inert. */
  onOpen: (() => void) | null
  onClose: () => void
  /** Why a list stopped. While set, the bar shows only it and Close player. */
  message?: string | null
  /** The bar mounted for a track after the first, whose title slides in rather than appears. */
  entering?: boolean
}

/**
 * Stop and Play for a link that plays in an embed. Its service pauses only from inside its own
 * player, so the player's one control unloads the embed and loads it again.
 */
export interface LinkPlayback {
  stopped: boolean
  /** Stops a playing link, or plays a stopped one. */
  toggle: () => void
}

/** The dock's control over the Now Playing panel beside the page. */
export interface PanelToggle {
  open: boolean
  onToggle: () => void
  /** The panel's id, which its controls name while it shows. */
  panelId: string
}

/**
 * The loaded item's title, which rises into place when the track changes, so a list playing
 * through shows each new tune arriving. The first title shows with the bar itself.
 */
export function TrackTitle({
  title,
  entering = false,
  className,
}: {
  title: string
  entering?: boolean
  className: string
}) {
  return (
    <AnimatePresence initial={entering}>
      <motion.span
        key={title}
        initial={{ opacity: 0, y: 6 }}
        animate={{ opacity: 1, y: 0 }}
        transition={{ duration: DURATION.base, ease: EASE }}
        className={className}
      >
        {title}
      </motion.span>
    </AnimatePresence>
  )
}

/**
 * The bar's play and pause, for its recording's transport. `ignorePress` returning true drops
 * a press, such as the lift of a gesture the bar handles itself.
 */
export function PlayToggle({
  transport,
  ignorePress,
  'aria-keyshortcuts': keyShortcuts,
}: {
  transport: RecordingTransport
  ignorePress?: () => boolean
  /** The keys that open the bar's menu. */
  'aria-keyshortcuts'?: string
}) {
  const playing = transport.state.playing
  return (
    <SmallPlayToggle
      playing={playing}
      label={playing ? PAUSE : PLAY}
      // Nothing is loaded to play until the audio is here.
      isDisabled={transport.status !== null}
      onPress={() => {
        if (!ignorePress?.()) transport.toggle()
      }}
      aria-keyshortcuts={keyShortcuts}
    />
  )
}

/**
 * The bar's Stop and Play, for a link's embed. `ignorePress` returning true drops a press, such
 * as the lift of a gesture the bar handles itself.
 */
export function LinkPlayToggle({
  playback,
  ignorePress,
  'aria-keyshortcuts': keyShortcuts,
}: {
  playback: LinkPlayback
  ignorePress?: () => boolean
  /** The keys that open the bar's menu. */
  'aria-keyshortcuts'?: string
}) {
  return (
    <SmallPlayToggle
      playing={!playback.stopped}
      stops
      label={playback.stopped ? PLAY : STOP}
      isDisabled={false}
      onPress={() => {
        if (!ignorePress?.()) playback.toggle()
      }}
      aria-keyshortcuts={keyShortcuts}
    />
  )
}

/** A list that stopped: its message where the item was, and Close player. */
export function MessageLine({ message }: { message: string }) {
  return (
    <span role="status" className="t-secondary text-secondary min-w-0 flex-1 truncate px-2">
      {message}
    </span>
  )
}

export function CloseButton({ onClose }: { onClose: () => void }) {
  return <IconButton icon={X} label={CLOSE_PLAYER} onPress={onClose} />
}

/**
 * Retry for a recording whose download failed. `ignorePress` returning true drops a press, such
 * as the lift of a gesture the bar handles itself.
 */
export function RetryButton({
  transport,
  ignorePress,
  'aria-keyshortcuts': keyShortcuts,
}: {
  transport: RecordingTransport
  ignorePress?: () => boolean
  /** The keys that open the bar's menu. */
  'aria-keyshortcuts'?: string
}) {
  if (!transport.canRetry) return null
  return (
    <Button
      label={RETRY}
      onPress={() => {
        if (!ignorePress?.()) transport.retry()
      }}
      aria-keyshortcuts={keyShortcuts}
    />
  )
}

/** The speed and pitch the recording plays at, shown only away from the defaults. */
export function PlaybackBadge({ transport }: { transport: RecordingTransport }) {
  const { speedText, pitchText } = transport
  if (!speedText && !pitchText) return null
  return (
    <span
      data-playback-badge
      className="t-caption t-num bg-field text-primary inline-flex h-6 shrink-0 items-center gap-1 rounded-(--radius-capsule) px-2"
    >
      {speedText && (
        <span>
          <span className="sr-only">{SPEED_LABEL} </span>
          {speedText}
        </span>
      )}
      {pitchText && (
        <span>
          <span className="sr-only">{PITCH_LABEL} </span>
          {pitchText}
        </span>
      )}
    </span>
  )
}
