import type { DOMAttributes, MouseEvent, ReactNode, Ref } from 'react'
import { mergeProps } from 'react-aria'
import { Link } from 'react-router'
import { useDestination } from './useDestination'
import type { Destination } from './destinations'

/**
 * A link to a destination. A plain click goes through `go`, so the destination reopens where
 * it last was and choosing the current one returns to its root; a modified click keeps the
 * browser's own behavior.
 */
export function DestinationLink({
  to,
  href,
  current,
  className,
  onChoose,
  describedBy,
  label,
  ref,
  triggerProps,
  children,
}: {
  to: Destination
  href: string
  current: boolean
  className: string
  /** Runs, and settles, before navigating, such as clearing the catalog's status scope. */
  onChoose?: () => void | Promise<unknown>
  describedBy?: string
  /** The accessible name, where the children do not say where the link goes. */
  label?: string
  ref?: Ref<HTMLAnchorElement>
  /** Focus and hover wiring from a tooltip trigger around the link. */
  triggerProps?: DOMAttributes<HTMLAnchorElement>
  children: ReactNode
}) {
  const { go } = useDestination()
  return (
    <Link
      ref={ref}
      to={href}
      aria-current={current ? 'page' : undefined}
      aria-describedby={describedBy}
      aria-label={label}
      className={className}
      {...mergeProps(triggerProps, {
        onClick: (event: MouseEvent<HTMLAnchorElement>) => {
          if (event.defaultPrevented || event.button !== 0) return
          if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return
          event.preventDefault()
          // A failed write is already surfaced by its owner; navigation still proceeds.
          void Promise.resolve(onChoose?.())
            .catch(() => {})
            .then(() => go(to))
        },
      })}
    >
      {children}
    </Link>
  )
}
