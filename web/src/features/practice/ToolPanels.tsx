import { useEffect, useMemo, useState } from 'react'
import { isAppleTouch } from '../../platform/appleTouch'
import { useFrame } from '../../platform/frame'
import { ISOLATE_LABEL, PITCH_LABEL, SPEED_LABEL } from '../../ui/player/playerToolCopy'
import { Sheet } from '../../ui/Sheet'
import { ToolPanelPopover } from '../../ui/ToolPopover'
import type { IsolateOutline } from '../player/isolate/isolateStage'
import type { IsolateSetting } from '../player/isolate/isolateSetting'
import { IsolatePanel } from './IsolatePanel'
import { createOutlineFeed } from './isolateOutlineFeed'
import { PitchPanel, type PitchSplit } from './PitchPanel'
import { SpeedPanel } from './SpeedPanel'

/** A player tool whose controls open in a panel. */
export type PanelTool = 'speed' | 'pitch' | 'isolate'

/** Each panel tool's name, which its button and its panel's heading show. */
export const PANEL_NAMES: Record<PanelTool, string> = {
  speed: SPEED_LABEL,
  pitch: PITCH_LABEL,
  isolate: ISOLATE_LABEL,
}

/** What the Isolate panel needs from the recording it plays. */
export interface IsolateControls {
  value: IsolateSetting
  isMono: boolean
  onChange: (setting: IsolateSetting) => void
  subscribeOutline: (fn: (outline: IsolateOutline) => void) => () => void
  /** The outline drawn belongs to this recording, and drops when it changes. */
  recordingId: string
}

/** The settings the panels show and change. */
export interface ToolSettings {
  speedPercent: number
  pitchCents: number
  onSpeed: (percent: number) => void
  onPitch: (cents: number) => void
  /** The engine could not build its audio stage, which runs pitch and isolate both. */
  stageUnavailable: boolean
  isolate: IsolateControls
}

/**
 * The Speed, Pitch, or Isolate panel `open` names: a sheet on the phone frame, elsewhere a
 * popover on `anchor`, the tool's button. The open tool is the caller's, so a frame change
 * moves the open panel to the other form with its value. Nothing here touches playback.
 */
export function ToolPanels({
  open,
  onClose,
  anchor,
  settings,
}: {
  open: PanelTool | null
  onClose: () => void
  anchor: HTMLElement | null
  settings: ToolSettings
}) {
  const phone = useFrame() === 'phone'
  const triggerRef = useMemo(() => ({ current: anchor }), [anchor])
  useRepositionOnPlayerResize(phone || open === null ? null : anchor)
  // The panel last opened, which a closing sheet keeps showing as it leaves.
  const [shown, setShown] = useState(open)
  if (open !== null && open !== shown) setShown(open)
  const tool = open ?? shown
  // Held here, which outlives each panel, so a pitch on a half semitone keeps its split on reopening.
  const [pitchSplit, setPitchSplit] = useState<PitchSplit | null>(null)
  const panel = tool && (
    <ToolPanel
      tool={tool}
      settings={settings}
      pitchSplit={pitchSplit}
      onPitchSplit={setPitchSplit}
    />
  )
  const onOpenChange = (isOpen: boolean) => {
    if (!isOpen) onClose()
  }
  if (phone) {
    return (
      <Sheet
        isOpen={open !== null}
        onOpenChange={onOpenChange}
        title={tool ? PANEL_NAMES[tool] : undefined}
        height="part"
        // The choices apply at once, so there is nothing for Cancel to undo.
        cancel={null}
      >
        {panel}
      </Sheet>
    )
  }
  return (
    <ToolPanelPopover
      data-tool-popover
      label={tool ? PANEL_NAMES[tool] : ''}
      // The tools are the player's last row, so the panel opens over them.
      placement="top"
      triggerRef={triggerRef}
      isOpen={open !== null && anchor !== null}
      onOpenChange={onOpenChange}
    >
      {panel}
    </ToolPanelPopover>
  )
}

/**
 * Places the open popover again when the player around `anchor` changes size. React Aria
 * places a popover again only when the window or the trigger resizes, but the page can move
 * the tools without either, such as when it switches to its side-by-side layout a moment after
 * the window grows. Pass null while no popover is open.
 */
function useRepositionOnPlayerResize(anchor: HTMLElement | null) {
  useEffect(() => {
    const player = anchor?.closest('[data-player-layout]')
    if (!player) return
    let first = true
    const observer = new ResizeObserver(() => {
      // The first callback reports the size the popover opened at.
      if (first) {
        first = false
        return
      }
      window.dispatchEvent(new Event('resize'))
    })
    observer.observe(player)
    return () => observer.disconnect()
  }, [anchor])
}

function ToolPanel({
  tool,
  settings,
  pitchSplit,
  onPitchSplit,
}: {
  tool: PanelTool
  settings: ToolSettings
  pitchSplit: PitchSplit | null
  onPitchSplit: (split: PitchSplit) => void
}) {
  // Safari suspends the Web Audio graph that shifts pitch and isolates once the phone locks.
  const lockNotice = isAppleTouch()
  switch (tool) {
    case 'speed':
      return <SpeedPanel value={settings.speedPercent} onChange={settings.onSpeed} />
    case 'pitch':
      return (
        <PitchPanel
          value={settings.pitchCents}
          onChange={settings.onPitch}
          heldSplit={pitchSplit}
          onSplit={onPitchSplit}
          unavailable={settings.stageUnavailable}
          lockNotice={lockNotice}
        />
      )
    case 'isolate':
      return (
        // A panel per recording, so another recording's outline never shows.
        <LiveIsolatePanel
          key={settings.isolate.recordingId}
          isolate={settings.isolate}
          unavailable={settings.stageUnavailable}
          lockNotice={lockNotice}
        />
      )
  }
}

/**
 * The Isolate panel with the engine's outline, followed while the panel is mounted: following
 * it engages the isolate stage, so it must stop once the panel closes.
 */
function LiveIsolatePanel({
  isolate,
  unavailable,
  lockNotice,
}: {
  isolate: IsolateControls
  unavailable: boolean
  lockNotice: boolean
}) {
  const { subscribeOutline } = isolate
  const [outline] = useState(createOutlineFeed)
  useEffect(() => subscribeOutline(outline.push), [subscribeOutline, outline])
  return (
    <IsolatePanel
      value={isolate.value}
      isMono={isolate.isMono}
      unavailable={unavailable}
      lockNotice={lockNotice}
      outline={outline}
      onChange={isolate.onChange}
    />
  )
}
