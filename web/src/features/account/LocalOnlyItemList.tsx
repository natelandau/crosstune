import type { LocalOnlyItem } from '../../db/unsentWork'
import { formatDuration } from '../../text/format'
import { recordingTitle } from '../recordings/recordingRow'
import { scanName } from '../scans/scanCopy'

/** The name the app gives the item elsewhere: a recording's title, or a scan's tune, else its number. */
function itemTitle(item: LocalOnlyItem): string {
  if (item.kind === 'scan') return item.tuneTitle ?? scanName(item.position)
  if (!item.recording) return item.tuneTitle ?? ''
  return recordingTitle({
    recording: item.recording,
    file: undefined,
    tuneId: item.recording.tune_id ?? null,
    tuneTitle: item.tuneTitle,
    tuneKey: null,
    holdsSplitAudio: false,
  })
}

/**
 * The recordings and scans on this device, by name and length, for a screen that is about to
 * remove them. Every screen that lists them before a delete uses it, so they read the same.
 */
export function LocalOnlyItemList({ items }: { items: readonly LocalOnlyItem[] }) {
  return (
    <ul className="bg-surface t-body m-0 flex w-full list-none flex-col gap-1 rounded-(--radius) px-4 py-3">
      {items.map((item) => (
        <li key={`${item.kind}:${item.id}`} className="flex items-baseline justify-between gap-3">
          <span className="min-w-0 truncate">{itemTitle(item)}</span>
          {item.kind === 'recording' && (
            <span className="t-num text-secondary shrink-0">{formatDuration(item.durationMs)}</span>
          )}
        </li>
      ))}
    </ul>
  )
}
