import { useRef } from 'react'
import { Maximize2, PanelRightClose, PanelRightOpen } from 'lucide-react'
import { Button } from '../../ui/Button'
import { NOW_PLAYING, NOW_PLAYING_PANEL_LABEL } from './fullPlayerCopy'
import { PANEL_BUTTON_FOCUS_KEY } from './nowPlayingPanelState'
import { DOCK_SCRUBBER_REM, dockBarFitsListToggles, useRootFontSize } from './nowPlayingPanelRoom'
import { useStampedDensity } from '../../platform/density'
import { useElementSize } from '../../ui/useElementSize'
import { OPEN_RECORDING } from './transportCopy'
import { PlayerTimes } from '../../ui/player/PlayerTimes'
import type { RecordingTransport } from './useRecordingTransport'
import { IconButton } from '../../ui/IconButton'
import {
  CloseButton,
  LinkPlayToggle,
  MessageLine,
  PlayToggle,
  RetryButton,
  TrackTitle,
  type BarProps,
  type PanelToggle,
} from './barParts'
import { QueueControls } from './QueueControls'
import { Scrubber } from './Scrubber'
import { transportNotice } from './transportNotice'

/**
 * Now playing on split and wide: a 48px bar across the foot of the detail pane, edge to edge.
 * Play and Pause (Stop for a link), the title, the scrubber between the elapsed and remaining
 * times, the list's controls while a list plays, then Now Playing and Close trailing. Where the
 * window has room for the Now Playing panel, the title and Now Playing open and close it;
 * elsewhere both open the full player. The title of playback a page started opens that page.
 */
export function DockBar({
  message,
  ...props
}: Omit<BarProps, 'detail'> & { panel: PanelToggle | null }) {
  if (message) {
    return (
      <div data-dock-bar className="flex h-12 items-center gap-2 px-3">
        <MessageLine message={message} />
        <CloseButton onClose={props.onClose} />
      </div>
    )
  }
  return <PlayingDockBar {...props} />
}

/**
 * The dock bar while an item is loaded. Shuffle and Repeat leave it first where the title would
 * have less than its least room, so the title stays readable at every text size and width.
 */
function PlayingDockBar({
  title,
  transport,
  linkPlayback,
  onOpen,
  onClose,
  entering,
  panel,
}: Omit<BarProps, 'detail' | 'message'> & { panel: PanelToggle | null }) {
  const barRef = useRef<HTMLDivElement>(null)
  const { width: barWidth } = useElementSize(barRef)
  const density = useStampedDensity()
  const rootFontSize = useRootFontSize()
  const hasRoomForListToggles = dockBarFitsListToggles({
    barWidth,
    rootFontSize,
    density,
    hasScrubber: transport !== null,
  })
  const shownTitle = <TrackTitle title={title} entering={entering} className="" />
  const panelState = panel && {
    'aria-expanded': panel.open,
    'aria-controls': panel.open ? panel.panelId : undefined,
  }
  const titleOpens = onOpen ?? panel?.onToggle
  return (
    <div ref={barRef} data-dock-bar className="flex h-12 items-center gap-2 px-3">
      {transport && <PlayToggle transport={transport} />}
      {linkPlayback && <LinkPlayToggle playback={linkPlayback} />}
      <span className="flex max-w-[40%] min-w-0 shrink">
        {titleOpens ? (
          <Button
            label={title}
            name={onOpen ? OPEN_RECORDING(title) : NOW_PLAYING_PANEL_LABEL(title)}
            shownLabel={shownTitle}
            truncate
            onPress={titleOpens}
            {...(onOpen ? {} : panelState)}
          />
        ) : (
          <span className="t-body min-w-0 truncate">{shownTitle}</span>
        )}
      </span>
      {transport ? <Place transport={transport} title={title} /> : <span className="flex-1" />}
      <QueueControls hasRoomForListToggles={hasRoomForListToggles} />
      {panel ? (
        <IconButton
          data-focus-key={PANEL_BUTTON_FOCUS_KEY}
          icon={panel.open ? PanelRightClose : PanelRightOpen}
          label={NOW_PLAYING}
          onPress={panel.onToggle}
          {...panelState}
        />
      ) : (
        onOpen && <IconButton icon={Maximize2} label={NOW_PLAYING} onPress={onOpen} />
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
      // A floor, so the title truncates before the scrubber narrows past use.
      className="flex flex-1 items-center gap-2"
      style={{ minWidth: `${DOCK_SCRUBBER_REM}rem` }}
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
