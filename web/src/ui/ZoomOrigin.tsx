import { ViewTransition } from 'react'

/**
 * Marks the control a `FullScreenCover` with the same `name` zooms out of, and back into on
 * close. With no `name` it marks nothing, for a frame where the cover does not zoom. Place it
 * inside a positioned control. It leaves while the cover is open, since a shared view
 * transition pairs one side leaving with the other arriving, and the opening and closing
 * updates must run in `startTransition` for the browser to animate them.
 */
export function ZoomOrigin({ name, away }: { name: string | undefined; away: boolean }) {
  if (away || name === undefined) return null
  return (
    // `default="none"` keeps the share pairing with the cover and drops the enter and exit
    // animations, so the origin takes no part in the page's other transitions.
    <ViewTransition name={name} share={ZOOM_CLASS} default="none">
      <span aria-hidden className="pointer-events-none absolute inset-0" />
    </ViewTransition>
  )
}

/** The view transition class `transitions.css` times a zoom with. */
export const ZOOM_CLASS = 'zoom'
