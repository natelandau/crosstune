import { useMemo } from 'react'
import { useStampedDensity, type Density } from '../../platform/density'
import { useMediaQuery } from '../../platform/mediaQuery'
import { useColumnWidth } from '../../layout/listColumnWidth'
import { NOW_PLAYING_PANEL_WIDTH_PX } from '../../theme/shape'
import { useTextSize } from '../../theme/appearance'

// The sidebar's width and its margin on each side, in rem. Change it with `Sidebar.tsx`.
const SIDEBAR_REM = 16
// The hairline between the list column and the detail column.
const COLUMN_SEPARATOR_PX = 1
/** The title's least room in the dock bar, in rem, enough for a few words. */
export const DOCK_TITLE_ROOM_REM = 6
/**
 * The dock bar at its fullest, in rem, as for a recording in a list: Play, the title at its
 * least room, the scrubber at its narrowest, the list's controls, Now Playing, and Close Player.
 * Every part of it scales with the text size. Measured in the app; measure again when the bar
 * gains a control or a control changes size.
 */
const FULL_DOCK_BAR_REM: Record<Density, number> = {
  pointer: 25.25 + DOCK_TITLE_ROOM_REM,
  touch: 28.75 + DOCK_TITLE_ROOM_REM,
}
/**
 * The dock bar's scrubber at its narrowest, with its times, in rem: `min-w-36` in `DockBar.tsx`.
 * A link's bar has no scrubber, so the same controls fit in that much less.
 */
const DOCK_SCRUBBER_REM = 9

/** What the window shares with the Now Playing panel on wide. */
export interface PanelNeighbors {
  /** The root font size in px, which the Text Size setting sets. */
  rootFontSize: number
  /** The list column's width in px. */
  listColumnWidth: number
  density: Density
}

/**
 * The narrowest window, in px, with room for the Now Playing panel beside the sidebar, the list
 * column, and the full dock bar, so no part of the bar is ever pushed under the panel.
 */
export function nowPlayingPanelMinWidth({
  rootFontSize,
  listColumnWidth,
  density,
}: PanelNeighbors): number {
  const scaled = (SIDEBAR_REM + FULL_DOCK_BAR_REM[density]) * rootFontSize
  return scaled + listColumnWidth + COLUMN_SEPARATOR_PX + NOW_PLAYING_PANEL_WIDTH_PX
}

/**
 * Whether the window has room for the Now Playing panel beside the full dock bar, at the text
 * size and density in use. Below it, a wide window opens the full player as split does.
 */
export function useNowPlayingPanelFits(): boolean {
  const density = useStampedDensity()
  const listColumnWidth = useColumnWidth()
  // The Text Size setting scales the root font, which a media query's rem does not follow, so
  // the query names the px the root font comes to.
  const rootFontSize = useRootFontSize()
  const minWidth = nowPlayingPanelMinWidth({ rootFontSize, listColumnWidth, density })
  return useMediaQuery(`(min-width: ${minWidth}px)`)
}

/** What decides whether the dock bar has room for Shuffle and Repeat. */
export interface DockBarRoom {
  /** The dock bar's width in whole px, as `clientWidth` gives it. */
  barWidth: number
  /** The root font size in px, which the Text Size setting sets. */
  rootFontSize: number
  density: Density
  /** The bar shows a recording's scrubber, which a link's bar does not. */
  hasScrubber: boolean
}

/**
 * Whether the dock bar keeps Shuffle and Repeat with the title still at its least room. Without
 * room, they leave the bar first and stay in the full player.
 */
export function dockBarFitsListToggles({
  barWidth,
  rootFontSize,
  density,
  hasScrubber,
}: DockBarRoom): boolean {
  const neededRem = FULL_DOCK_BAR_REM[density] - (hasScrubber ? 0 : DOCK_SCRUBBER_REM)
  // The bar's width is measured in whole px, so the floor keeps this in step with the panel's
  // fractional threshold: wherever the panel shows, the bar keeps Shuffle and Repeat.
  return barWidth >= Math.floor(neededRem * rootFontSize)
}

/**
 * The root font size in px, for room counted in rem outside CSS. Read again only as the Text
 * Size setting changes, which applies it to the root before this renders.
 */
export function useRootFontSize(): number {
  const textSize = useTextSize()
  return useMemo(
    () => parseFloat(getComputedStyle(document.documentElement).fontSize),
    // eslint-disable-next-line react-hooks/exhaustive-deps -- the root's font follows the setting
    [textSize],
  )
}
