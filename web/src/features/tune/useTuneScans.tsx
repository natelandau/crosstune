import { Plus } from 'lucide-react'
import { startTransition, useRef, useState, type ReactNode } from 'react'
import { MAX_SCANS } from '../../commands/scans'
import type { ScanFile } from '../../db/scans'
import type { LocalScan } from '../../db/types'
import {
  ADD_SCANS,
  CHOOSE_SCAN_FILES,
  openScanName,
  SCAN_LIMIT_NOTE,
  SCANS,
} from '../scans/scanCopy'
import type { ScanViewOrigin } from '../scans/scanViewLog'
import { useAddScans } from '../scans/useAddScans'
import { useScans } from '../scans/useScans'
import { ScanViewer } from '../scans/ScanViewer'
import { IconButton } from '../../ui/IconButton'
import { PressableRow } from '../../ui/PressableRow'
import { ZoomOrigin } from '../../ui/ZoomOrigin'
import { ScanThumbnail } from './ScanThumbnail'
import { useFrame } from '../../platform/frame'

const TUNE_PAGE: ScanViewOrigin = { context: 'tune' }
const NO_SCANS: LocalScan[] = []
const NO_FILES = new Map<string, ScanFile>()

/** The name a thumbnail and the viewer share, so the viewer zooms out of that thumbnail. */
const scanZoomName = (scanId: string) => `scan-zoom-${scanId}`

export interface TuneScansParts {
  /** Whether there is at least one scan; undefined until the scans have read. */
  has: boolean | undefined
  /** Opens the file picker that adds scans. */
  add: () => void
  /** True while an add is running. */
  adding: boolean
  /** Add, for the heading of the section that shows the scans. */
  controls: ReactNode
  /** The thumbnails, which open the viewer at their page, with the limit note. */
  content: ReactNode
  /** Why the last add failed, which can follow a first add that left no scans. */
  error: string | null
  /** The hidden file picker and the viewer, mounted with or without
   * scans so Add works from anywhere on the page. */
  overlays: ReactNode
}

/**
 * A tune's scans as a row of thumbnails that open the viewer, with Add taking image files from
 * the device. The page places each part, so Add can sit in a heading or in the page's add
 * button.
 */
export function useTuneScans(tuneId: string): TuneScansParts {
  const data = useScans(tuneId)
  const scans = data?.scans ?? NO_SCANS
  const files = data?.files ?? NO_FILES
  const empty = scans.length === 0
  const full = scans.length >= MAX_SCANS
  // The scan the viewer opened on, or null while it is closed. By id too, since a move in the
  // viewer reorders the thumbnails under it.
  const [viewing, setViewing] = useState<{ index: number; scanId: string } | null>(null)
  // In a transition, so the viewer zooms out of the thumbnail and back into it.
  // A shared transition name only where the list is hidden: phone and split.
  const zoomName = useFrame() === 'wide' ? undefined : scanZoomName
  const view = (opened: { index: number; scanId: string } | null) =>
    startTransition(() => setViewing(opened))
  const { adding, error, add } = useAddScans(tuneId, scans.length)
  const picker = useRef<HTMLInputElement>(null)
  const start = () => picker.current?.click()

  const controls = (
    <IconButton icon={Plus} label={ADD_SCANS} isDisabled={full || adding} onPress={start} />
  )

  const content = (
    <>
      {!empty && (
        <ul aria-label={SCANS} className="flex gap-3 overflow-x-auto pb-1">
          {scans.map((scan, index) => (
            <li key={scan.id} data-scan-id={scan.id} className="shrink-0">
              <PressableRow
                variant="tile"
                aria-label={openScanName(index)}
                className="border-default relative border"
                onPress={() => view({ index, scanId: scan.id })}
              >
                <ScanThumbnail scan={scan} file={files.get(scan.id)} />
                <ZoomOrigin name={zoomName?.(scan.id)} away={viewing?.scanId === scan.id} />
              </PressableRow>
            </li>
          ))}
        </ul>
      )}
      {full && <p className="t-secondary text-secondary pt-2">{SCAN_LIMIT_NOTE}</p>}
    </>
  )

  const overlays = (
    <>
      {/* The native picker cannot be relabeled or sized, so it hides behind Add and stays out
          of the tab order, with its own name for anyone reading the tree. */}
      <input
        ref={picker}
        type="file"
        accept="image/*"
        multiple
        aria-label={CHOOSE_SCAN_FILES}
        tabIndex={-1}
        className="sr-only"
        onChange={(event) => {
          const files = Array.from(event.target.files ?? [])
          event.target.value = ''
          if (files.length > 0) void add(files)
        }}
      />
      <ScanViewer
        tuneId={tuneId}
        startIndex={viewing?.index ?? 0}
        origin={TUNE_PAGE}
        zoomName={viewing ? zoomName?.(viewing.scanId) : undefined}
        isOpen={viewing !== null}
        onOpenChange={(open) => {
          if (!open) view(null)
        }}
      />
    </>
  )

  return {
    has: data === undefined ? undefined : !empty,
    add: start,
    adding,
    error,
    controls,
    content,
    overlays,
  }
}
