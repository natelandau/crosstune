import { Children, isValidElement, type ReactNode } from 'react'
import { useFrame } from '../../platform/frame'

/**
 * The player's row of tools. On the phone each tool takes an equal share, so tools line up
 * under the player. Elsewhere each tool keeps a fixed width and gap, centered under the
 * transport, so the row and the transport read as one group. A row too narrow for every tool,
 * such as on a zoomed-in phone, wraps onto more rows.
 */
export function ToolRow({ children }: { children: ReactNode }) {
  const spreads = useFrame() === 'phone'
  return (
    <div
      className={
        spreads
          ? 'grid grid-cols-[repeat(auto-fit,minmax(4rem,1fr))] items-start gap-y-3'
          : 'flex flex-wrap items-start justify-center gap-x-2 gap-y-3'
      }
    >
      {/* toArray drops a null or false child, which would otherwise take an empty cell. */}
      {Children.toArray(children).map((child, i) => (
        <div
          key={isValidElement(child) ? child.key : i}
          className={`flex min-w-0 justify-center ${spreads ? '' : 'w-16'}`}
        >
          {child}
        </div>
      ))}
    </div>
  )
}
