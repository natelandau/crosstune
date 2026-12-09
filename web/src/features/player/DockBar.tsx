import { Maximize2 } from 'lucide-react'
import { OPEN_RECORDING } from './transportCopy'
import { PlayerTimes } from '../../ui/player/PlayerTimes'
import type { RecordingTransport } from './useRecordingTransport'
import { IconButton } from '../../ui/IconButton'
import {
  CloseButton,
  MessageLine,
  PlayToggle,
  RetryButton,
  TrackTitle,
  type BarProps,
} from './barParts'
import { QueueControls } from './QueueControls'
import { Scrubber } from './Scrubber'
import { transportNotice } from './transportNotice'

/**
 * Now playing on split and wide: a 48px bar across the foot of the detail pane, edge to edge.
 * Play and Pause, the title, the scrubber between the elapsed and remaining times, the list's
 * controls while a list plays, then Expand and Close trailing.
 */
export function DockBar({
  title,
  transport,
  onOpen,
  onClose,
  message,
  entering,
}: Omit<BarProps, 'detail'>) {
  if (message) {
    return (
      <div data-dock-bar className="flex h-12 items-center gap-2 px-3">
        <MessageLine message={message} />
        <CloseButton onClose={onClose} />
      </div>
    )
  }
  return (
    <div data-dock-bar className="flex h-12 items-center gap-2 px-3">
      {transport && <PlayToggle transport={transport} />}
      <TrackTitle
        title={title}
        entering={entering}
        className="t-body max-w-[40%] min-w-0 shrink truncate"
      />
      {transport ? <Place transport={transport} title={title} /> : <span className="flex-1" />}
      <QueueControls tone="bar" />
      {(transport || onOpen) && (
        <IconButton
          icon={Maximize2}
          label={OPEN_RECORDING(title)}
          isDisabled={!onOpen}
          onPress={() => onOpen?.()}
        />
      )}
      <CloseButton onClose={onClose} />
    </div>
  )
}

/** Where the recording is, or why it cannot play yet. */
function Place({ transport, title }: { transport: RecordingTransport; title: string }) {
  const notice = transportNotice(transport)
  if (notice) {
    return (
      <span className="flex min-w-0 flex-1 items-center gap-2">
        <span role="status" className="t-secondary text-secondary min-w-0 truncate">
          {notice}
        </span>
        <RetryButton transport={transport} />
      </span>
    )
  }
  const { playhead, state } = transport
  return (
    <PlayerTimes
      playhead={playhead}
      lengthMs={state.lengthMs}
      className="flex min-w-0 flex-1 items-center gap-2"
      timeClassName="t-caption t-num text-secondary shrink-0"
    >
      <Scrubber
        title={title}
        playhead={playhead}
        lengthMs={state.lengthMs}
        onSeek={transport.seek}
      />
    </PlayerTimes>
  )
}
