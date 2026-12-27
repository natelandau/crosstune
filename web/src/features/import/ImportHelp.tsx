import { CircleHelp } from 'lucide-react'
import { TAP_AREA } from '../../ui/tapArea'

/** A link to a public help page, so the rules of an import live in one place. */
export function ImportHelp({ label, href }: { label: string; href: string }) {
  return (
    <a
      href={href}
      target="_blank"
      rel="noopener noreferrer"
      className={`t-body text-primary inline-flex min-h-(--size-regular) items-center gap-2 px-4 pt-2 ${TAP_AREA}`}
    >
      <CircleHelp className="size-4 shrink-0" aria-hidden />
      {label}
    </a>
  )
}
