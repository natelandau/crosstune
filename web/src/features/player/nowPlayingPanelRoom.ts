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
/**
 * The dock bar at its fullest, in rem, as for a recording in a list: Play, the title with room
 * for a few words, the scrubber at its narrowest, the list's controls, Now Playing, and Close
 * Player. Every part of it scales with the text size. Measured in the app; measure again when
 * the bar gains a control or a control changes size.
 */
const FULL_DOCK_BAR_REM: Record<Density, number> = { pointer: 31.25, touch: 34.75 }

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
  const textSize = useTextSize()
  const density = useStampedDensity()
  const listColumnWidth = useColumnWidth()
  // The Text Size setting scales the root font, which a media query's rem does not follow, so
  // the query names the px the root font comes to. Read again only as the setting changes,
  // which applies it to the root before this renders.
  const rootFontSize = useMemo(
    () => parseFloat(getComputedStyle(document.documentElement).fontSize),
    // eslint-disable-next-line react-hooks/exhaustive-deps -- the root's font follows the setting
    [textSize],
  )
  const minWidth = nowPlayingPanelMinWidth({ rootFontSize, listColumnWidth, density })
  return useMediaQuery(`(min-width: ${minWidth}px)`)
}
