import type { JSX } from 'react'

/**
 * A React Aria button's `render` that sets `aria-keyshortcuts`, which React Aria leaves out of
 * the props it passes to the element. Undefined, so the default element renders, when there are
 * no shortcuts to name.
 */
export function withKeyShortcuts(
  keyShortcuts: string | undefined,
): ((props: JSX.IntrinsicElements['button']) => JSX.Element) | undefined {
  if (!keyShortcuts) return undefined
  return function ButtonWithKeyShortcuts(props) {
    return <button {...props} aria-keyshortcuts={keyShortcuts} />
  }
}
