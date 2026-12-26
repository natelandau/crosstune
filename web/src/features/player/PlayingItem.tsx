import { useMemo } from 'react'
import { Link, useLocation } from 'react-router'
import { destination } from '../../layout/destinations'
import { RECORDING, recordingDateLabel } from '../../text/format'
import { Waveform } from '../../ui/player/Waveform'
import { TAP_AREA } from '../../ui/tapArea'
import { providerLabel } from '../links/display'
import { shownPeaks } from '../practice/recordingRange'
import { tunePageFor } from '../recording/recordingPageParent'
import { keepRecordingsView } from '../../layout/recordingsView'
import { keyModeLabel } from '../tune/keyMode'
import { useLiveTune } from '../tune/useLiveTune'
import { QUEUE_PLACE } from './fullPlayerCopy'
import { PROGRESS } from './transportCopy'
import { transportNotice } from './transportNotice'
import { tuneIdOf, type DockShown } from './useDockItem'
import { usePlaybackQueue, type ActiveQueue } from './usePlaybackQueue'
import type { RecordingTransport } from './useRecordingTransport'

// The parts the full player and the Now Playing panel both show of what plays.

/**
 * The playing item's title, as a link to its tune's page in the tab that shows, whatever plays
 * it; plain text for an item with no tune.
 */
export function PlayingTitle({
  id,
  hidden,
  title,
  tuneId,
  onNavigate,
  className = '',
}: {
  id?: string
  hidden?: boolean
  title: string
  tuneId: string | null
  /** Runs as the link opens the page, such as to lower the sheet it sits in. */
  onNavigate?: () => void
  className?: string
}) {
  const { pathname, search } = useLocation()
  const path = tuneId === null ? null : tunePageFor(pathname, tuneId)
  const to = path === null ? null : keepRecordingsView(path, search)
  return (
    <h2
      id={id}
      hidden={hidden}
      className={`t-heading m-0 max-w-full text-center break-words ${className}`}
    >
      {to === null ? (
        title
      ) : (
        // In place when the tune's page already shows, so Back leaves it.
        <Link
          to={to}
          replace={path === pathname}
          onClick={onNavigate}
          className={`text-primary inline-flex min-h-(--target) max-w-full items-center justify-center break-words ${TAP_AREA}`}
        >
          {title}
        </Link>
      )}
    </h2>
  )
}

/**
 * The list or tune that plays, and where in it, as a link to its page; nothing while no queue
 * runs.
 */
export function QueuePlaceLink({ onNavigate }: { onNavigate?: () => void }) {
  const { active } = usePlaybackQueue()
  const { pathname, search } = useLocation()
  if (!active) return null
  return (
    <div className="flex min-w-0 flex-col items-center text-center">
      <Link
        to={keepRecordingsView(sourcePath(active, pathname), search)}
        onClick={onNavigate}
        className="t-secondary text-primary inline-flex min-h-(--target) max-w-full items-center break-words"
      >
        {QUEUE_PLACE(active.name, active.position, active.count)}
      </Link>
    </div>
  )
}

function sourcePath({ source }: ActiveQueue, pathname: string): string {
  return source.kind === 'list'
    ? `${destination('lists').root}/${source.listId}`
    : tunePageFor(pathname, source.tuneId)
}

/** What the playing item is, under its title: its kind, date, and its tune's key. */
function TrackLine({ tuneId, parts }: { tuneId: string | null; parts: readonly string[] }) {
  const key = useTuneKey(tuneId)
  const line = key ? [...parts, key] : parts
  if (line.length === 0) return null
  return (
    <p className="t-secondary text-secondary m-0 max-w-full text-center break-words">
      {line.join(' · ')}
    </p>
  )
}

/** The key of tune `tuneId` as a row shows it, such as `Am`; null without one. */
function useTuneKey(tuneId: string | null): string | null {
  const tune = useLiveTune(tuneId)
  if (!tune?.key) return null
  return `${tune.key}${keyModeLabel(tune.key, tune.modes[0]).suffix}`
}

/** The line under a playing item's title, for a recording or a link. */
export function PlayingLine({ shown }: { shown: DockShown }) {
  const parts =
    shown.kind === 'recording'
      ? [RECORDING, recordingDateLabel(shown.recording)]
      : [providerLabel(shown.link)]
  return <TrackLine tuneId={tuneIdOf(shown)} parts={parts} />
}

/**
 * A playing recording's waveform, trimmed as it plays, that seeks it: the full player's scrubber,
 * or, `decorative`, a pointer-only strip beside a bar whose scrubber the keyboard moves.
 */
export function PlayingWaveform({
  shown,
  title,
  transport,
  size,
  decorative,
}: {
  shown: Extract<DockShown, { kind: 'recording' }>
  title: string
  transport: RecordingTransport
  size: 'scrubber' | 'strip'
  decorative?: true
}) {
  const { recording, file } = shown
  const peaks = useMemo(() => shownPeaks(recording, file ?? undefined), [recording, file])
  const { playhead, state } = transport
  return (
    <Waveform
      size={size}
      decorative={decorative}
      peaks={peaks?.peaks ?? null}
      loudest={peaks?.loudest}
      lengthMs={state.lengthMs}
      positionMs={playhead}
      label={PROGRESS(title)}
      disabled={transportNotice(transport) !== null || state.lengthMs === 0}
      onSeek={transport.seek}
    />
  )
}
