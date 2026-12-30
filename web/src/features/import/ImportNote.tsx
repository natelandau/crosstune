import { CircleAlert } from 'lucide-react'
import type { ReactNode } from 'react'

/**
 * Says why a part of the import cannot be used now, with what the person can do about it. Keep it
 * on the page with a null text while there is no reason, as a screen reader hears only a change.
 */
export function ImportNote({ text, children }: { text: string | null; children?: ReactNode }) {
  const isShown = text !== null
  return (
    <div
      className={
        isShown ? 'bg-tint mt-4 flex items-start gap-3 rounded-(--radius) px-4 py-3' : undefined
      }
    >
      {isShown && <CircleAlert className="text-accent size-5 shrink-0" aria-hidden />}
      <div className={isShown ? 'flex min-w-0 flex-1 flex-col items-start gap-3' : undefined}>
        <p role="status" className="t-secondary">
          {text}
        </p>
        {isShown && children}
      </div>
    </div>
  )
}
