import { LOOKING_UP_LINKS, linksLookedUpText } from '../importCopy'
import type { LookupProgress } from './resolveLinks'

/** Shows how far a slow read is, while the person can still go back. */
export function ReadingPage({ progress }: { progress: LookupProgress | null }) {
  if (!progress) return null
  const { done, total } = progress
  const text = linksLookedUpText(done, total)
  return (
    <div className="px-4 pt-6">
      <p className="t-body font-semibold">{LOOKING_UP_LINKS}</p>
      <p className="t-secondary t-num text-secondary pt-1">{text}</p>
      <div
        role="progressbar"
        aria-label={LOOKING_UP_LINKS}
        aria-valuemin={0}
        aria-valuemax={total}
        aria-valuenow={done}
        aria-valuetext={text}
        className="bg-field mt-3 h-1 overflow-hidden rounded-full"
      >
        <div
          className="bg-text-secondary h-full rounded-full"
          style={{ width: `${(done / total) * 100}%` }}
        />
      </div>
    </div>
  )
}
