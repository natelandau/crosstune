import { AnimatePresence } from 'motion/react'
import { useLayoutEffect, useRef, useState, type CSSProperties, type ReactNode } from 'react'
import { Outlet } from 'react-router'
import { useFrame } from '../platform/frame'
import { StorageWarning } from '../features/account/StorageWarning'
import { EmbedHostProvider } from '../features/player/EmbedHost'
import { NowPlaying } from '../features/player/NowPlaying'
import { NowPlayingPanelSlotContext } from '../features/player/nowPlayingPanelState'
import { NowPlayingProvider, NowPlayingSlot } from '../layout/NowPlayingSlot'
import { SelectionSlot } from '../layout/selectionSlot'
import { Sidebar } from './Sidebar'
import { TabBar } from './TabBar'
import { useElementSize } from '../ui/useElementSize'
import { useShellBars } from '../layout/shellBars'

const TOAST_GAP_PX = 8

/**
 * The frame around every destination: the tab bar under one pane on the phone, the sidebar
 * beside the content on split and wide. The route's content fills the main region.
 */
export function Shell({ children }: { children?: ReactNode }) {
  const [panelSlot, setPanelSlot] = useState<HTMLElement | null>(null)
  // One provider above both frames, so a resize keeps whatever is docked. The embed host and
  // the panel's place sit above the docked node, which reaches them through the slot's portal.
  return (
    <EmbedHostProvider>
      <NowPlayingPanelSlotContext value={panelSlot}>
        <NowPlayingProvider>
          <NowPlaying />
          <Frame panelSlotRef={setPanelSlot}>{children ?? <Outlet />}</Frame>
        </NowPlayingProvider>
      </NowPlayingPanelSlotContext>
    </EmbedHostProvider>
  )
}

/**
 * The sidebar and the tab bar come and go around the content, which keeps its place in the
 * tree on every frame, so a resize never remounts the screen and loses its state. On the phone
 * the tab bar and now playing float over the foot of the content, which runs to the bottom of
 * the screen and scrolls beneath them. Their height is `--float-clearance`, which the panes pad
 * their ends by so a last row can scroll clear. While a screen selects, its selection bar takes
 * the tab bar's place; while an edit mode takes the whole screen, nothing does.
 */
function Frame({
  panelSlotRef,
  children,
}: {
  /** Takes the place beside the content where the Now Playing panel shows, on wide only. */
  panelSlotRef: (element: HTMLElement | null) => void
  children: ReactNode
}) {
  const frame = useFrame()
  const phone = frame === 'phone'
  const bars = useShellBars()
  const [slot, setSlot] = useState<HTMLDivElement | null>(null)
  const floatRef = useRef<HTMLDivElement>(null)
  const { height: floatHeight } = useElementSize(floatRef)
  // A toast with no now playing to rise above clears the floating bar instead.
  useLayoutEffect(() => {
    if (!phone || !floatHeight) return
    const root = document.documentElement.style
    root.setProperty('--shell-clearance', `${floatHeight + TOAST_GAP_PX}px`)
    return () => {
      root.removeProperty('--shell-clearance')
    }
  }, [phone, floatHeight])
  return (
    // The whole frame, bars included, is what scales back behind a touch sheet.
    <SelectionSlot value={slot}>
      <div
        data-sheet-root
        className="bg-page text-primary flex h-dvh"
        style={phone ? ({ '--float-clearance': `${floatHeight}px` } as CSSProperties) : undefined}
      >
        {!phone && <Sidebar />}
        <div className="flex min-w-0 flex-1 flex-col">
          <StorageWarning />
          <div data-float-pane className="relative min-h-0 flex-1">
            <div data-shell-scroller className="relative h-full overflow-y-auto">
              {children}
            </div>
            {/* Always mounted, so its size is watched across frame changes. */}
            <div
              ref={floatRef}
              hidden={!phone}
              // The side inset narrows while the tab bar shows only icons, the one way four tabs
              // and Record fit side by side in the narrowest windows.
              className={`pointer-events-none absolute inset-x-0 bottom-0 flex flex-col gap-2 px-(--tab-bar-inset) [--tab-bar-inset:1.3125rem] *:pointer-events-auto has-[[data-tab-icons-only]]:px-1 ${
                bars === 'selection'
                  ? 'pb-2'
                  : 'pb-[max(21px,calc(env(safe-area-inset-bottom)-13px))]'
              }`}
            >
              {phone && <NowPlayingSlot floating />}
              {/* Not on load: only a selection or an edit mode starting or ending moves the tab bar. */}
              <AnimatePresence initial={false}>
                {phone && bars === 'tabs' && <TabBar key="tabs" />}
              </AnimatePresence>
            </div>
          </div>
          {!phone && <NowPlayingSlot />}
          {phone && <div ref={setSlot} className="contents" />}
        </div>
        {frame === 'wide' && <div ref={panelSlotRef} className="contents" />}
      </div>
    </SelectionSlot>
  )
}
