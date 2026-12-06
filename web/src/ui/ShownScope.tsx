import { createContext, useContext, type ReactNode } from 'react'

const ShownContext = createContext(true)

/**
 * Mark whether the content in `children` is on screen, for content that stays mounted while
 * hidden, such as a list under a pushed page or a mode panel that is not chosen. A scope inside
 * a hidden one is hidden too.
 */
export function ShownScope({ shown, children }: { shown: boolean; children: ReactNode }) {
  const outer = useContext(ShownContext)
  return <ShownContext value={outer && shown}>{children}</ShownContext>
}

/**
 * Whether the caller's content is on screen, for something that must not happen out of sight,
 * such as a one-time tip. True outside every `ShownScope`.
 */
// eslint-disable-next-line react-refresh/only-export-components
export function useScopeShown(): boolean {
  return useContext(ShownContext)
}
