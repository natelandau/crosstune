import { animate, motion, useReducedMotionConfig } from 'motion/react'
import {
  useCallback,
  useEffect,
  useId,
  useLayoutEffect,
  useMemo,
  useRef,
  useState,
  type ReactNode,
} from 'react'
import { createPortal } from 'react-dom'
import { providerLabel } from '../links/display'
import { usePagePlayback } from './pagePlayback'
import { PLAYER_REGION } from './playerCopy'
import { playerItemOf, tuneIdOf, useDockItem, type DockShown } from './useDockItem'
import { sourceKey } from './playQueue'
import { usePlaybackQueue } from './usePlaybackQueue'
import { startOf, usePlayer } from './usePlayer'
import { usePlayerFocusReturn } from './usePlayerFocusReturn'
import { useRecordingTransport } from './useRecordingTransport'
import { usePracticeHolds } from '../practice/practiceHolds'
import { useFrame } from '../../platform/frame'
import { useNowPlaying } from '../../layout/NowPlayingSlot'
import type { BarProps, LinkPlayback, PanelToggle } from './barParts'
import { DockBar } from './DockBar'
import { EmbedPanel } from './EmbedPanel'
import { FullPlayer, LinkTrack, RecordingTrack } from './FullPlayer'
import { LinkPanelTrack, NowPlayingPanel, RecordingPanelTrack } from './NowPlayingPanel'
import {
  panelButton,
  setNowPlayingPanelOpen,
  useNowPlayingPanelOpen,
  useNowPlayingPanelSlot,
} from './nowPlayingPanelState'
import { PhoneBar } from './PhoneBar'
import { useOpenRecordingPage } from './recordingPageOpener'
import { usePlayerReports } from './usePlayerReports'
import { useNowPlayingPanelFits } from './nowPlayingPanelRoom'
import { DURATION, EASE } from '../../theme/motion'
import { isFocusLost } from '../../ui/paneFocus'
import { useLatest } from '../../ui/useLatest'

// The gap between the toast and the bar it sits above.
const TOAST_GAP_PX = 8

// The picture of a closed bar still sliding out; one at most, since a new bar replaces it.
let leaving: HTMLElement | null = null

/**
 * Leaves an inert copy of the closing bar where it was and slides the bar down out of its box,
 * so it leaves the way it came. A copy, because the bar's own tree holds the transport, which
 * must stop the moment the player closes. The copy is of the whole slot, background and all, pinned
 * over the slot's place on the page, since the slot leaves the page with the bar.
 */
function slideOut(section: HTMLElement) {
  const slot = section.closest<HTMLElement>('[data-now-playing]') ?? section
  const { left, top, width, height } = slot.getBoundingClientRect()
  section.dataset.leavingBar = ''
  const ghost = slot.cloneNode(true) as HTMLElement
  delete section.dataset.leavingBar
  const bar = ghost.querySelector<HTMLElement>('[data-leaving-bar]') ?? ghost
  delete bar.dataset.leavingBar
  ghost.inert = true
  ghost.setAttribute('aria-hidden', 'true')
  // Never found as the slot by code that looks for the one on the page.
  ghost.removeAttribute('data-now-playing')
  bar.removeAttribute('aria-label')
  for (const named of ghost.querySelectorAll('[id]')) named.removeAttribute('id')
  // The live embed belongs to the bar, never its copy.
  for (const owner of ghost.querySelectorAll('[aria-owns]')) owner.removeAttribute('aria-owns')
  const body = bar.firstElementChild
  if (!body) return
  Object.assign(ghost.style, {
    position: 'fixed',
    left: `${left}px`,
    top: `${top}px`,
    width: `${width}px`,
    height: `${height}px`,
    margin: '0',
    pointerEvents: 'none',
  })
  leaving?.remove()
  leaving = ghost
  document.body.append(ghost)
  void animate(body, { y: '100%' }, { duration: DURATION.base, ease: EASE }).finished.then(() => {
    ghost.remove()
    if (leaving === ghost) leaving = null
  })
}

/**
 * Docks the loaded item in the shell's now-playing slot: the phone bar above the tab bar, or
 * the dock across the foot of the detail pane. A list that stopped keeps the bar, with nothing
 * loaded, to say why until it is closed. While a recording's page shows the loaded recording,
 * the page is the player and the bar stays hidden, still mounted, so the audio plays on, unless a
 * list or tune queue plays it, when the bar stays to control the queue. Mount
 * it once, inside the shell.
 */
export function NowPlaying() {
  const { set } = useNowPlaying()
  const { onPage } = usePagePlayback()
  const { shown, title } = useDockItem()
  const { endMessage: message, end, active } = usePlaybackQueue()
  const focusRef = usePlayerFocusReturn()
  // A queue playing the recording leads its playback, so the page is only a look at it and the
  // bar stays to control the queue.
  const hidden = onPage && active === null

  // The bar reads the transport and the frame itself, so the docked node changes only when
  // what it shows does.
  const bar = useMemo(
    () =>
      message !== null || shown ? (
        <BarFrame focusRef={focusRef}>
          <NowPlayingBar
            shown={shown}
            title={title}
            message={message}
            onEnd={() => end('closed')}
          />
        </BarFrame>
      ) : null,
    [message, end, shown, title, focusRef],
  )
  // The bar and whether it hides change in one update, so a bar that goes as its page goes is
  // never put back in a slot to slide out.
  useLayoutEffect(() => {
    set(bar, hidden)
  }, [set, bar, hidden])
  useEffect(() => () => set(null), [set])
  return null
}

function BarFrame({
  focusRef,
  children,
}: {
  focusRef: (element: HTMLElement) => () => void
  children: ReactNode
}) {
  const sectionRef = useRef<HTMLElement>(null)
  const reduceMotionRef = useLatest(useReducedMotionConfig() ?? false)
  // Before the section leaves the page, so its copy can take its place.
  useLayoutEffect(() => {
    leaving?.remove()
    leaving = null
    const section = sectionRef.current
    // The setting as the bar closes, not as it opened.
    const reduceMotion = reduceMotionRef
    return () => {
      if (section?.isConnected && !reduceMotion.current) slideOut(section)
    }
  }, [reduceMotionRef])
  const ref = useCallback(
    (element: HTMLElement) => {
      sectionRef.current = element
      const release = focusRef(element)
      return () => {
        release()
        sectionRef.current = null
      }
    },
    [focusRef],
  )
  useToastClearance(sectionRef)
  return (
    <section
      ref={ref}
      aria-label={PLAYER_REGION}
      // Clipped, so the bar rises out of its own box rather than over the tab bar. The slot
      // paints the background, which differs between the docked bar and the phone's floating card.
      className="overflow-hidden"
    >
      <motion.div initial={{ y: '100%' }} animate={{ y: 0 }}>
        {children}
      </motion.div>
    </section>
  )
}

/** The control a track's bar or full player had focus on as it left, for the next track's. */
interface TrackFocus {
  /** The control's `data-focus-key`. */
  key: string
  /** The bar's slot or the full player's body, which outlast a track. */
  root: HTMLElement
}

/** What a track bar needs to open the full player or the Now Playing panel, and fill them. */
interface Expansion {
  /** Opens the full player; null where the window has room for the panel instead. */
  expand: (() => void) | null
  /** Opens and closes the Now Playing panel; null but where the window has room for it. */
  panel: PanelToggle | null
  /** The Now Playing panel's body while it shows. */
  panelBody: HTMLElement | null
  /** Lowers the full player. */
  collapse: () => void
  /** The full player's body while it shows, opening or closing. */
  body: HTMLElement | null
  /** Shows Up Next in the full player in place of the track. */
  showUpNext: () => void
  savedFocusRef: { current: TrackFocus | null }
}

/**
 * The bar for the loaded item, or for why a list stopped, and the full player it expands into.
 * It outlasts each item, so the sheet stays up as the queue moves on.
 */
function NowPlayingBar({
  shown,
  title,
  message,
  onEnd,
}: {
  shown: DockShown | null
  title: string
  message: string | null
  onEnd: () => void
}) {
  const track = shown === null ? null : sourceKey(playerItemOf(shown))
  // Whether the bar has shown another track since it opened, so a new one's title slides in
  // while the first shows with the bar.
  const [seen, setSeen] = useState({ track, changed: false })
  if (track !== null && seen.track !== track) setSeen({ track, changed: seen.track !== null })
  const stopped = message !== null
  // The full player is for where the panel has no room beside the full bar: the phone, split,
  // and a narrow wide window. A window grown to room for the panel, or a list that stops,
  // lowers it.
  const panelFits = useNowPlayingPanelFits()
  const roomForPanel = useFrame() === 'wide' && panelFits
  const [expanded, setExpanded] = useState(false)
  if (expanded && (roomForPanel || stopped)) setExpanded(false)
  // The sheet keeps the last title and tune through its close.
  const tuneId = shown === null ? null : tuneIdOf(shown)
  const [sheetItem, setSheetItem] = useState({ title, tuneId })
  if (shown && (title !== sheetItem.title || tuneId !== sheetItem.tuneId)) {
    setSheetItem({ title, tuneId })
  }
  const [body, setBody] = useState<HTMLDivElement | null>(null)
  const savedFocusRef = useRef<TrackFocus | null>(null)
  const root = useRef<HTMLDivElement>(null)
  const stoppedRef = useLatest(stopped)
  const collapse = useCallback(() => setExpanded(false), [])
  const reports = usePlayerReports()
  const reportsRef = useLatest(reports)
  const [showingUpNext, setShowingUpNext] = useState(false)
  const showUpNext = useCallback(() => {
    setShowingUpNext(true)
    reportsRef.current.upNextOpened()
  }, [reportsRef])
  // The Now Playing panel shows beside every page on wide while an item plays and the window
  // has room for it, the playing recording's own page too, so the page never jumps sideways as
  // a list moves on.
  const panelSlot = useNowPlayingPanelSlot()
  const panelOpen = useNowPlayingPanelOpen()
  const panelShown = panelOpen && roomForPanel && panelSlot !== null && shown !== null && !stopped
  const panelId = useId()
  const [panelBody, setPanelBody] = useState<HTMLDivElement | null>(null)
  const togglePanel = useCallback(() => {
    setNowPlayingPanelOpen(!panelOpen)
    if (!panelOpen) reportsRef.current.playerOpened('panel')
  }, [panelOpen, reportsRef])
  const { close: closePlayer } = usePlayer()
  const closePanel = useCallback(() => {
    // Before the panel leaves, so focus moves straight from Hide Now Playing to the panel button.
    panelButton()?.focus()
    setNowPlayingPanelOpen(false)
  }, [])
  // A stopped list ends the run of tracks, so the next play starts with focus where it is.
  useLayoutEffect(() => {
    if (stopped) savedFocusRef.current = null
  }, [stopped])
  // A list that stopped under the sheet leaves only the bar's Close, which takes focus.
  const onClosed = () => {
    setShowingUpNext(false)
    if (stoppedRef.current) root.current?.querySelector<HTMLElement>('button')?.focus()
  }
  const expansion: Expansion = {
    expand: roomForPanel
      ? null
      : () => {
          setExpanded(true)
          reports.playerOpened('sheet')
        },
    panel: roomForPanel ? { open: panelShown, onToggle: togglePanel, panelId } : null,
    // Only once the panel's body is on the page, so a link's embed moves from the bar's box to
    // the panel's in one commit and its frame never goes without a box.
    panelBody: panelShown ? panelBody : null,
    collapse,
    body,
    showUpNext,
    savedFocusRef,
  }
  return (
    <div ref={root} className="contents">
      {message !== null ? (
        <Bar
          title=""
          detail={null}
          transport={null}
          linkPlayback={null}
          onOpen={null}
          message={message}
          onClose={onEnd}
        />
      ) : shown?.kind === 'recording' ? (
        // Keyed, since the transport takes a later blob as the same recording's replaced.
        <RecordingBar
          key={shown.recording.id}
          shown={shown}
          title={title}
          entering={seen.changed}
          expansion={expansion}
        />
      ) : shown ? (
        <LinkBar shown={shown} title={title} entering={seen.changed} expansion={expansion} />
      ) : null}
      <FullPlayer
        isOpen={expanded}
        title={sheetItem.title}
        tuneId={sheetItem.tuneId}
        onClose={collapse}
        onClosePlayer={closePlayer}
        onClosed={onClosed}
        bodyRef={setBody}
        showingUpNext={showingUpNext}
        onShowingUpNextChange={setShowingUpNext}
      />
      {panelShown && (
        <NowPlayingPanel
          id={panelId}
          slot={panelSlot}
          tuneId={tuneId}
          title={title}
          bodyRef={setPanelBody}
          onHide={closePanel}
          onClosePlayer={closePlayer}
        />
      )}
    </div>
  )
}

/**
 * Puts focus back on the control it was on when the last track's bar left, by its
 * `data-focus-key`, so Next Tune keeps focus as the queue moves on. The saved focus is spent on
 * mount whether or not it lands, and lands only when focus left with the last bar.
 */
function useTrackFocus(savedFocusRef: { current: TrackFocus | null }) {
  useLayoutEffect(() => {
    const saved = savedFocusRef.current
    savedFocusRef.current = null
    // Focus left on the page, not lost with the last bar, stays there.
    if (isFocusLost() && saved?.root.isConnected) {
      saved.root.querySelector<HTMLElement>(`[data-focus-key="${CSS.escape(saved.key)}"]`)?.focus()
    }
    // Runs before the track's elements leave the page, while the control still has focus.
    return () => {
      const focused = document.activeElement
      if (!(focused instanceof HTMLElement)) return
      const key = focused.closest<HTMLElement>('[data-focus-key]')?.dataset.focusKey
      const root = focused.closest<HTMLElement>('[data-now-playing], [data-full-player-body]')
      if (key && root) savedFocusRef.current = { key, root }
    }
  }, [savedFocusRef])
}

/**
 * A playing link's embed over its bar, or in the Now Playing panel while it shows. A press on
 * the bar opens the full player, or the panel where the window has room for it.
 */
function LinkBar({
  shown,
  title,
  entering,
  expansion,
}: {
  shown: Extract<DockShown, { kind: 'link' }>
  title: string
  entering: boolean
  expansion: Expansion
}) {
  const { body, panelBody } = expansion
  useTrackFocus(expansion.savedFocusRef)
  const { linkStopped, stopLink, restartLink } = usePlayer()
  const playback: LinkPlayback = {
    stopped: linkStopped,
    toggle: linkStopped ? restartLink : stopLink,
  }
  return (
    <>
      {!panelBody && <EmbedPanel embed={shown.embed} title={title} stopped={linkStopped} />}
      <Bar
        title={title}
        detail={providerLabel(shown.link)}
        transport={null}
        linkPlayback={playback}
        onOpen={expansion.expand}
        panel={expansion.panel}
        entering={entering}
      />
      {body &&
        createPortal(
          <LinkTrack
            shown={shown}
            title={title}
            playback={playback}
            onShowUpNext={expansion.showUpNext}
          />,
          body,
        )}
      {panelBody &&
        createPortal(
          <LinkPanelTrack shown={shown} title={title} stopped={linkStopped} />,
          panelBody,
        )}
    </>
  )
}

function RecordingBar({
  shown,
  title,
  entering,
  expansion,
}: {
  shown: Extract<DockShown, { kind: 'recording' }>
  title: string
  entering: boolean
  expansion: Expansion
}) {
  const { recording, file, tuneTitle } = shown
  // Above the frame's choice of bar, so a resize keeps the recording loaded and playing.
  const holds = usePracticeHolds()
  const player = usePlayer()
  const start = startOf(player, { kind: 'recording', id: recording.id })
  const transport = useRecordingTransport({
    recording,
    file,
    title,
    held: () => holds.held(recording.id),
    appliesSavedSettings: player.appliesSavedSettings,
    start,
  })
  const openPage = useOpenRecordingPage()
  const openRecording = openPage
    ? () =>
        openPage(recording.id, {
          tab: 'practice',
          source: 'player',
          tuneId: recording.tune_id ?? null,
        })
    : null
  const { body, panelBody, collapse, showUpNext } = expansion
  useTrackFocus(expansion.savedFocusRef)
  // Playback the recording's page started belongs to that page, so the bar's item opens the
  // page.
  const onOpen = player.appliesSavedSettings ? openRecording : expansion.expand
  return (
    <>
      <Bar
        title={title}
        // A recording with no label already takes its tune's name as its title.
        detail={recording.label !== null ? tuneTitle : null}
        transport={transport}
        linkPlayback={null}
        onOpen={onOpen}
        panel={expansion.panel}
        entering={entering}
      />
      {body &&
        createPortal(
          <RecordingTrack
            shown={shown}
            title={title}
            transport={transport}
            onShowUpNext={showUpNext}
            onOpenRecording={
              openRecording &&
              (() => {
                collapse()
                openRecording()
              })
            }
          />,
          body,
        )}
      {panelBody &&
        createPortal(
          <RecordingPanelTrack
            shown={shown}
            title={title}
            transport={transport}
            onOpenRecording={openRecording}
          />,
          panelBody,
        )}
    </>
  )
}

/** Close player closes the player, unless the caller gives its own Close. */
function Bar({
  onClose,
  panel = null,
  ...props
}: Omit<BarProps, 'onClose'> & { onClose?: () => void; panel?: PanelToggle | null }) {
  const { close } = usePlayer()
  const phone = useFrame() === 'phone'
  const closing = onClose ?? close
  return phone ? (
    <PhoneBar {...props} onClose={closing} />
  ) : (
    <DockBar {...props} onClose={closing} panel={panel} />
  )
}

const TOAST_PROPERTIES = ['--toast-bottom', '--toast-left', '--toast-right'] as const
type ToastProperty = (typeof TOAST_PROPERTIES)[number]

/**
 * Places the toast above the bar while the bar shows, centered on the pane the bar docks in.
 * The bar's slot sits at the foot of its column, so whatever lies below it, such as the tab
 * bar, is cleared too.
 */
function useToastClearance(sectionRef: { current: HTMLElement | null }) {
  useLayoutEffect(() => {
    const section = sectionRef.current
    if (!section) return
    const root = document.documentElement.style
    let observed: Element[] = []
    // A hidden bar has no slot, and the toast drops to wherever it sits with no bar.
    const clear = () => {
      for (const name of TOAST_PROPERTIES) root.removeProperty(name)
    }
    const measure = () => {
      // The slot is laid out unmoved while the bar rises inside it.
      const slot = section.closest('[data-now-playing]')
      if (!slot) return clear()
      const watch = [slot, slot.previousElementSibling].filter((el): el is Element => !!el)
      if (watch.some((el, i) => el !== observed[i])) {
        observer.disconnect()
        observed = watch
        for (const el of watch) observer.observe(el)
        observer.observe(section)
      }
      const rect = slot.getBoundingClientRect()
      // The slot spans the pane it docks in, so the toast centers on the detail pane on split
      // and wide, and on the window on the phone.
      const px: Record<ToastProperty, number> = {
        '--toast-bottom': window.innerHeight - rect.top + TOAST_GAP_PX,
        '--toast-left': rect.left,
        '--toast-right': window.innerWidth - rect.right,
      }
      for (const name of TOAST_PROPERTIES) root.setProperty(name, `${Math.max(px[name], 0)}px`)
    }
    // A frame later, so the whole layout has settled before the slot is read.
    let frame = 0
    const schedule = () => {
      cancelAnimationFrame(frame)
      frame = requestAnimationFrame(measure)
    }
    const observer = new ResizeObserver(schedule)
    observer.observe(section)
    window.addEventListener('resize', schedule)
    return () => {
      cancelAnimationFrame(frame)
      observer.disconnect()
      window.removeEventListener('resize', schedule)
      clear()
    }
  }, [sectionRef])
}
