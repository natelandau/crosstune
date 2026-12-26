import { X } from 'lucide-react'
import type { ReactNode } from 'react'
import type { LocalOnlyItem } from '../../db/unsentWork'
import { CLOSE } from '../../ui/confirmCopy'
import { ErrorLine } from '../../ui/ErrorLine'
import { IconButton } from '../../ui/IconButton'
import { Mark } from '../../ui/Mark'
import { countScans } from '../stats/copy'
import { countRecordings } from '../../text/format'

/** One line per kind of item, such as "2 recordings", leaving out a kind with none. */
function keptCountLines(items: readonly LocalOnlyItem[]): string[] {
  const recordings = items.filter((item) => item.kind === 'recording').length
  const scans = items.length - recordings
  return [
    recordings > 0 ? countRecordings(recordings) : null,
    scans > 0 ? countScans(scans) : null,
  ].filter((line) => line !== null)
}

/**
 * Use for every full-page screen about kept data, so each one has the same layout. `list`
 * shows under `body`, then a count of `countedItems`, then `error`, then `actions`. The Close
 * button shows only with `onClose`.
 */
export function KeptDataScreen({
  title,
  body,
  list,
  countedItems,
  error,
  actions,
  onClose,
}: {
  title: string
  body: string
  list?: ReactNode
  countedItems: readonly LocalOnlyItem[]
  error: string | null
  actions: ReactNode
  onClose?: () => void
}) {
  return (
    <main className="relative flex min-h-dvh items-center justify-center p-4">
      {onClose && (
        <div className="absolute end-2 top-2">
          <IconButton icon={X} label={CLOSE} onPress={onClose} />
        </div>
      )}
      <div className="max-w-auth flex w-full flex-col items-center gap-4 text-center">
        <Mark className="h-18" />
        <h1 className="t-page-title m-0">{title}</h1>
        <p className="t-body text-secondary m-0">{body}</p>
        {list}
        {keptCountLines(countedItems).map((line) => (
          <p key={line} className="t-body m-0">
            {line}
          </p>
        ))}
        <ErrorLine error={error} place="stack" />
        {actions}
      </div>
    </main>
  )
}
