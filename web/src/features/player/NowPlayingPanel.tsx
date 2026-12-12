import { PanelRightClose, X } from 'lucide-react'
import { useLayoutEffect, useRef, type Ref } from 'react'
import { createPortal } from 'react-dom'
import { Button } from '../../ui/Button'
import { HeadingLevelContext } from '../../ui/headingLevel'
import { IconButton } from '../../ui/IconButton'
import { focusPaneTarget, isFocusLost } from '../../ui/paneFocus'
import { EmbedBox } from './EmbedHost'
import { QueuePlaceLink, PlayingLine, PlayingTitle, PlayingWaveform } from './PlayingItem'
import { HIDE_NOW_PLAYING, NOW_PLAYING, OPEN_RECORDING_PAGE } from './fullPlayerCopy'
import { panelButton } from './nowPlayingPanelState'
import { CLOSE_PLAYER } from './transportCopy'
import { CLOSES_PLAYER_ATTRIBUTE } from './usePlayerFocusReturn'
import type { DockShown } from './useDockItem'
import { isMultiItemQueueRunning, usePlaybackQueue } from './usePlaybackQueue'
import type { RecordingTransport } from './useRecordingTransport'
import { UpNext } from './UpNext'

/**
 * Wide's Now Playing: a column beside the page, as music players have, with the
 * playing item over where the queue is and Up Next. What plays fills `bodyRef`, from the bar
 * that holds the item's transport, as in the phone's full player. Shuffle and Repeat stay in
 * the bar.
 */
export function NowPlayingPanel({
  id,
  slot,
  title,
  tuneId,
  bodyRef,
  onHide,
  onClosePlayer,
}: {
  /** The id the bar's controls name the panel by. */
  id: string
  /** The shell's place for the panel, beside its content. */
  slot: HTMLElement
  /** The playing item's title. */
  title: string
  /** The playing item's tune, whose page its title opens; null for none. */
  tuneId: string | null
  bodyRef: Ref<HTMLDivElement>
  /** Hides the panel, leaving playback as it is. */
  onHide: () => void
  /** Ends playback and the queue, as the bar's Close Player does. */
  onClosePlayer: () => void
}) {
  const { active } = usePlaybackQueue()
  const queue = isMultiItemQueueRunning(active) ? active : null
  const asideRef = useRef<HTMLElement>(null)
  useFocusOnLeave(asideRef)
  return createPortal(
    <aside
      ref={asideRef}
      id={id}
      aria-label={NOW_PLAYING}
      data-now-playing-panel
      className="border-default bg-page w-now-playing-panel flex shrink-0 flex-col overflow-y-auto border-s"
    >
      <header className="flex justify-between px-2 pt-2">
        <IconButton icon={PanelRightClose} label={HIDE_NOW_PLAYING} onPress={onHide} />
        <IconButton
          {...{ [CLOSES_PLAYER_ATTRIBUTE]: '' }}
          icon={X}
          label={CLOSE_PLAYER}
          onPress={onClosePlayer}
        />
      </header>
      <HeadingLevelContext value={2}>
        <div className="flex flex-col items-center gap-4 px-4 pb-4">
          <PlayingTitle title={title} tuneId={tuneId} />
          <div ref={bodyRef} data-now-playing-panel-body className="w-full" />
          <QueuePlaceLink />
        </div>
        {queue && <UpNext queue={queue} />}
      </HeadingLevelContext>
    </aside>,
    slot,
  )
}

/**
 * Puts focus on the bar's panel button, or its first control, or the page, when the panel
 * leaves with focus inside it, such as when the list stops or Hide Now Playing is pressed on the
 * playing recording's page, so focus never drops to the page's body.
 */
function useFocusOnLeave(asideRef: { current: HTMLElement | null }) {
  useLayoutEffect(() => {
    const aside = asideRef.current
    return () => {
      if (!aside?.contains(document.activeElement)) return
      // A frame later, once the bar for what follows is on the page.
      requestAnimationFrame(() => {
        if (!isFocusLost()) return
        const bar = document.querySelector<HTMLElement>('[data-now-playing]:not([hidden])')
        // The bar hides on the playing recording's page, which then takes focus.
        const control = panelButton() ?? bar?.querySelector<HTMLElement>('button')
        if (control) return control.focus()
        // As the columns hand focus to a page: its title.
        const title = document.querySelector<HTMLElement>('main h1')
        if (title) focusPaneTarget(title)
      })
    }
  }, [asideRef])
}

/** What the panel shows of a recording: what it is, its waveform, and Open Recording. */
export function RecordingPanelTrack({
  shown,
  title,
  transport,
  onOpenRecording,
}: {
  shown: Extract<DockShown, { kind: 'recording' }>
  title: string
  transport: RecordingTransport
  /** Opens the recording's page; null where none can open. */
  onOpenRecording: (() => void) | null
}) {
  return (
    <div className="flex flex-col items-center gap-4">
      <PlayingLine shown={shown} />
      <div className="w-full">
        {/* The bar's scrubber is the slider a keyboard moves; this one takes the pointer. */}
        <PlayingWaveform
          shown={shown}
          title={title}
          transport={transport}
          size="strip"
          decorative
        />
      </div>
      {onOpenRecording && (
        <Button label={OPEN_RECORDING_PAGE} variant="secondary" onPress={onOpenRecording} />
      )}
    </div>
  )
}

/** What the panel shows of a link: what it is, and the service's own player at panel width. */
export function LinkPanelTrack({
  shown,
  title,
  stopped,
}: {
  shown: Extract<DockShown, { kind: 'link' }>
  title: string
  /** The link's embed is unloaded; the bar holds its Stop and Play. */
  stopped: boolean
}) {
  return (
    <div className="flex flex-col items-center gap-4">
      <PlayingLine shown={shown} />
      <EmbedBox embed={shown.embed} title={title} layer="page" stopped={stopped} />
    </div>
  )
}
