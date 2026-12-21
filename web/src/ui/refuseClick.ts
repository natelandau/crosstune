export function refuse(event: Event): void {
  event.stopPropagation()
  event.preventDefault()
}

/** Refuses a pointer's click. One with no detail comes from a key, a screen reader, or code. */
export function refuseClick(click: MouseEvent): void {
  if (click.detail !== 0) refuse(click)
}

/**
 * Refuses the click the browser may send after a drag's lift, which lands on whatever row is there
 * by then. It comes before any new press, so one that never comes refuses nothing later.
 */
export function refuseNextClick(): void {
  const waiting = new AbortController()
  const options = { capture: true, signal: waiting.signal }
  window.addEventListener(
    'click',
    (click) => {
      waiting.abort()
      refuseClick(click)
    },
    options,
  )
  window.addEventListener('pointerdown', () => waiting.abort(), options)
}
