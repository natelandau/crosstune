import { ChevronDown, ChevronLeft, ListMusic, X } from 'lucide-react'
import { useEffect, useId, useRef, type ReactNode, type Ref } from 'react'
import { clamp } from '../../math'
import { Button } from '../../ui/Button'
import { BACK } from '../../ui/confirmCopy'
import { IconButton } from '../../ui/IconButton'
import { PlayerTimes } from '../../ui/player/PlayerTimes'
import { Transport, type TransportPlay } from '../../ui/player/Transport'
import { Sheet } from '../../ui/Sheet'
import { RetryButton, type LinkPlayback } from './barParts'
import { EmbedBox } from './EmbedHost'
import { useFollowEmbed } from './embedHostContext'
import { HIDE_PLAYER, OPEN_RECORDING_PAGE, UP_NEXT } from './fullPlayerCopy'
import { hasShuffleAndRepeat } from './playQueue'
import { ListToggle } from './QueueControls'
import { CLOSE_PLAYER, PAUSE, PLAY, STOP } from './transportCopy'
import { CLOSES_PLAYER_ATTRIBUTE } from './usePlayerFocusReturn'
import { transportNotice } from './transportNotice'
import type { DockShown } from './useDockItem'
import { isMultiItemQueueRunning, usePlaybackQueue } from './usePlaybackQueue'
import type { RecordingTransport } from './useRecordingTransport'
import { UpNext } from './UpNext'
import { QueuePlaceLink, PlayingLine, PlayingTitle, PlayingWaveform } from './PlayingItem'

/**
 * The phone's full player: a full-height sheet the now-playing bar expands into. It holds where
 * the queue is and the way back to its list or tune; what plays fills `bodyRef`, from the bar
 * that holds the item's transport, so a new item keeps the sheet up. No practice tools, settings,
 * or badges: outside its own page a recording plays as recorded. While a queue of several items
 * plays, Up Next takes the track's place, with Back to return to it.
 */
export function FullPlayer({
  isOpen,
  title,
  tuneId,
  onClose,
  onClosePlayer,
  onClosed,
  bodyRef,
  showingUpNext,
  onShowingUpNextChange,
}: {
  isOpen: boolean
  /** The playing item's title, which names the sheet. */
  title: string
  /** The playing item's tune, whose page its title opens; null for none. */
  tuneId: string | null
  /** Lowers the sheet, leaving playback as it is. */
  onClose: () => void
  /** Ends playback and the queue, as the bar's Close Player does. */
  onClosePlayer: () => void
  /** Runs once the sheet has left the page. */
  onClosed: () => void
  bodyRef: Ref<HTMLDivElement>
  /** Up Next shows in place of the track; the track's Up Next button turns it on. */
  showingUpNext: boolean
  onShowingUpNextChange: (showing: boolean) => void
}) {
  const titleId = useId()
  const followEmbed = useFollowEmbed()
  const { active } = usePlaybackQueue()
  const queue = isMultiItemQueueRunning(active) ? active : null
  // Up Next shows only while several items play, as its button does.
  const upNext = showingUpNext && queue !== null
  // A queue that stops, gives way to a single item, or drops to one item takes Up Next with
  // it, so a later queue opens on its track.
  useEffect(() => {
    if (showingUpNext && !upNext) onShowingUpNextChange(false)
  }, [showingUpNext, upNext, onShowingUpNextChange])
  const leadingRef = useSwapFocus(upNext)
  // The sheet carries a frame it holds across the screen as it rises and falls.
  useEffect(() => followEmbed(), [isOpen, followEmbed])
  return (
    <Sheet
      isOpen={isOpen}
      onOpenChange={(open) => {
        if (!open) onClose()
      }}
      onClosed={onClosed}
      height="full"
      cancel={null}
      keepsPlayerKeys
      onMove={followEmbed}
      labelledBy={titleId}
      header={
        <FullPlayerHeader
          onClose={onClose}
          onClosePlayer={onClosePlayer}
          onBack={upNext ? () => onShowingUpNextChange(false) : undefined}
          leadingRef={leadingRef}
        />
      }
      accessory={
        upNext &&
        hasShuffleAndRepeat(queue.source.kind) && (
          <div className="flex items-center justify-center gap-6">
            <ListToggle kind="shuffle" />
            <ListToggle kind="repeat" />
          </div>
        )
      }
    >
      <PlayingTitle
        id={titleId}
        hidden={upNext}
        title={title}
        tuneId={tuneId}
        onNavigate={onClose}
        className="pt-4"
      />
      {/* Hidden, not unmounted, under Up Next, so the track's transport and embed play on; a
          hidden box hides the embed's frame over it. */}
      <div ref={bodyRef} hidden={upNext} data-full-player-body />
      {upNext && <UpNext queue={queue} />}
    </Sheet>
  )
}

const UP_NEXT_FOCUS_KEY = 'up-next'

/**
 * Moves focus to Back as Up Next opens, and as it closes to the track's Up Next button, or to
 * Hide Player when the queue no longer offers Up Next, since the control pressed leaves the
 * screen with the content it swapped out. `leadingRef` is the header's leading button: Back or
 * Hide Player.
 */
function useSwapFocus(upNext: boolean): Ref<HTMLButtonElement> {
  const leadingRef = useRef<HTMLButtonElement>(null)
  const shown = useRef(upNext)
  useEffect(() => {
    if (shown.current === upNext) return
    shown.current = upNext
    const upNextButton = upNext
      ? null
      : document.querySelector<HTMLElement>(
          `[data-full-player-body] [data-focus-key="${UP_NEXT_FOCUS_KEY}"]`,
        )
    ;(upNextButton ?? leadingRef.current)?.focus()
  }, [upNext])
  return leadingRef
}

/** The row of buttons under the transport, which wraps when they do not fit side by side. */
function TrackActions({ children }: { children: ReactNode }) {
  return <div className="flex flex-wrap justify-center gap-3 empty:hidden">{children}</div>
}

/** Opens Up Next while a queue of several items plays. */
function UpNextButton({ onPress }: { onPress: () => void }) {
  const { active } = usePlaybackQueue()
  if (!isMultiItemQueueRunning(active)) return null
  return (
    <Button
      data-focus-key={UP_NEXT_FOCUS_KEY}
      label={UP_NEXT}
      icon={ListMusic}
      variant="secondary"
      onPress={onPress}
    />
  )
}

/**
 * The chevron that lowers the sheet, or Back while Up Next shows, the list or tune that plays,
 * which opens its page, and Close Player, which ends playback.
 */
function FullPlayerHeader({
  onClose,
  onClosePlayer,
  onBack,
  leadingRef,
}: {
  onClose: () => void
  onClosePlayer: () => void
  onBack?: () => void
  /** Whichever of Back and Hide Player shows. */
  leadingRef: Ref<HTMLButtonElement>
}) {
  return (
    <header className="grid grid-cols-[minmax(max-content,1fr)_minmax(0,auto)_minmax(max-content,1fr)] items-center gap-2 px-2 pt-2">
      <span className="flex">
        {onBack ? (
          <IconButton ref={leadingRef} icon={ChevronLeft} label={BACK} onPress={onBack} />
        ) : (
          <IconButton ref={leadingRef} icon={ChevronDown} label={HIDE_PLAYER} onPress={onClose} />
        )}
      </span>
      <QueuePlaceLink onNavigate={onClose} />
      <span className="flex justify-end">
        <IconButton
          {...{ [CLOSES_PLAYER_ATTRIBUTE]: '' }}
          icon={X}
          label={CLOSE_PLAYER}
          onPress={onClosePlayer}
        />
      </span>
    </header>
  )
}

/** The full player's track under its title: line, stage, transport, and actions. */
function TrackLayout({
  line,
  stage,
  transport,
  actions,
}: {
  line: ReactNode
  stage: ReactNode
  transport: ReactNode
  actions?: ReactNode
}) {
  return (
    <div data-full-player className="flex flex-col pt-1 pb-4">
      {line}
      <div className="flex flex-col gap-6 pt-6">
        {stage}
        {transport}
        {actions}
      </div>
    </div>
  )
}

/**
 * A recording's part of the full player: the whole recording as the scrubber with its times,
 * then the transport: previous and next while a queue plays, else the 15-second skips.
 */
export function RecordingTrack({
  shown,
  title,
  transport,
  onOpenRecording,
  onShowUpNext,
}: {
  shown: Extract<DockShown, { kind: 'recording' }>
  title: string
  transport: RecordingTransport
  /** Opens the recording's page; null where none can open. */
  onOpenRecording: (() => void) | null
  onShowUpNext: () => void
}) {
  const notice = transportNotice(transport)
  const { playhead, state } = transport
  return (
    <TrackLayout
      line={<PlayingLine shown={shown} />}
      stage={
        <div className="flex flex-col gap-2">
          <PlayingWaveform shown={shown} title={title} transport={transport} size="scrubber" />
          {notice ? (
            <div className="flex flex-wrap items-center justify-center gap-2">
              <span role="status" className="t-secondary text-secondary">
                {notice}
              </span>
              <RetryButton transport={transport} />
            </div>
          ) : (
            <PlayerTimes
              playhead={playhead}
              lengthMs={state.lengthMs}
              className="t-caption t-num text-secondary flex justify-between"
            />
          )}
        </div>
      }
      transport={
        <QueueTransport
          play={{
            playing: state.playing,
            playLabel: state.playing ? PAUSE : PLAY,
            onTogglePlay: transport.toggle,
          }}
          disabled={transport.status !== null}
          onSkip={(deltaMs) =>
            transport.seek(clamp(playhead.get() + deltaMs, 0, transport.state.lengthMs))
          }
        />
      }
      actions={
        <TrackActions>
          {onOpenRecording && (
            <Button label={OPEN_RECORDING_PAGE} variant="secondary" onPress={onOpenRecording} />
          )}
          <UpNextButton onPress={onShowUpNext} />
        </TrackActions>
      }
    />
  )
}

/**
 * A link's part of the full player: the service's own player, which plays, pauses, and seeks,
 * then Stop and Play, between previous and next while a queue plays.
 */
export function LinkTrack({
  shown,
  title,
  playback,
  onShowUpNext,
}: {
  shown: Extract<DockShown, { kind: 'link' }>
  title: string
  playback: LinkPlayback
  onShowUpNext: () => void
}) {
  return (
    <TrackLayout
      line={<PlayingLine shown={shown} />}
      stage={
        <EmbedBox embed={shown.embed} title={title} layer="overlay" stopped={playback.stopped} />
      }
      transport={
        <QueueTransport
          play={{
            playing: !playback.stopped,
            playLabel: playback.stopped ? PLAY : STOP,
            onTogglePlay: playback.toggle,
            stops: true,
          }}
          disabled={false}
          onSkip={null}
        />
      }
      actions={
        <TrackActions>
          <UpNextButton onPress={onShowUpNext} />
        </TrackActions>
      }
    />
  )
}

/**
 * The transport under the stage. While a queue of several items plays: previous and next, with
 * Shuffle and Repeat either side for a list. One item: the 15-second skips, or, for an embed,
 * whose place they cannot move, play alone.
 */
function QueueTransport({
  play,
  disabled,
  onSkip,
}: {
  play: TransportPlay
  disabled: boolean
  /** Null for an embed. */
  onSkip: ((deltaMs: number) => void) | null
}) {
  const queue = usePlaybackQueue()
  const { active } = queue
  // A queue of one item plays as one item does.
  if (!isMultiItemQueueRunning(active)) {
    return onSkip ? (
      <Transport {...play} disabled={disabled} sides="skip15" onSkip={onSkip} />
    ) : (
      <Transport {...play} disabled={disabled} sides="none" />
    )
  }
  return (
    <div className="flex items-center justify-between gap-1">
      <ListToggle kind="shuffle" />
      <div className="min-w-0 flex-1">
        <Transport
          {...play}
          disabled={disabled}
          sides="tunes"
          onPrevious={queue.previous}
          onNext={queue.next}
          canGoPrevious={active.canGoPrevious}
          canGoNext={active.canGoNext}
        />
      </div>
      <ListToggle kind="repeat" />
    </div>
  )
}
