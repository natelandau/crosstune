import { LoaderCircle } from 'lucide-react'
import { LOOKING_UP_LINKS, linksLookedUpText, READING_LIST } from '../importCopy'
import type { LookupProgress } from './resolveLinks'

/** Shows how far a slow lookup of links is, while the person can still go back. */
export function ReadingPage({ progress }: { progress: LookupProgress | null }) {
  if (!progress) return null
  const { done, total } = progress
  const text = linksLookedUpText(done, total)
  return (
    <div className="px-4 pt-6">
      <p className="t-body font-semibold">{LOOKING_UP_LINKS}</p>
      <p className="t-secondary t-num text-secondary pt-1">{text}</p>
      <ReadingBar name={LOOKING_UP_LINKS} text={text} done={done} total={total} />
    </div>
  )
}

/** Shows that AI reads a pasted list, whose read has no steps to count. */
export function ReadingTextPage() {
  return (
    <div role="status" aria-label={READING_LIST} className="grid place-items-center pt-16">
      <LoaderCircle
        className="text-secondary size-6 animate-spin motion-reduce:animate-none"
        aria-hidden
      />
    </div>
  )
}

/** How much of a slow read is done. */
export function ReadingBar({
  name,
  text,
  done,
  total,
}: {
  name: string
  /** What a screen reader reads as the value, in place of a share. */
  text?: string
  done: number
  total: number
}) {
  return (
    <div
      role="progressbar"
      aria-label={name}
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
  )
}
