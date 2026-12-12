// Twin of shape.css: the shape values that script needs as numbers.

/** `--radius-capsule` in px, for Motion, which keeps a radius round under a scale only from a number in style. */
export const CAPSULE_RADIUS_PX = 9999

/** `--radius-walkthrough-card` in px, for the card's fill, which Motion carries from page to page. */
export const WALKTHROUGH_CARD_RADIUS_PX = 24

/** `--walkthrough-desktop-min-width` and `--walkthrough-desktop-min-height` in px, for the media query that picks the walkthrough's desktop layout. */
export const WALKTHROUGH_DESKTOP_MIN_PX = { width: 900, height: 600 } as const

/** `--container-now-playing-panel` in px, for planning the window width the panel needs. */
export const NOW_PLAYING_PANEL_WIDTH_PX = 320
