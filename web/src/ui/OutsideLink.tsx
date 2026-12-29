import { ArrowUpRight } from 'lucide-react'
import { TAP_AREA } from './tapArea'

/** A link on a line of its own that opens a page outside the app in a new tab. */
export function OutsideLink({ href, children }: { href: string; children: string }) {
  return (
    <a
      href={href}
      target="_blank"
      rel="noopener noreferrer"
      className={`text-accent inline-flex items-center gap-1 ${TAP_AREA}`}
    >
      {children}
      <ArrowUpRight className="size-4 shrink-0" aria-hidden />
    </a>
  )
}
