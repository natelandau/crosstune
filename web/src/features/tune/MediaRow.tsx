import { ArrowUpRight, AudioLines, ExternalLink, SquareArrowOutUpRight } from 'lucide-react'
import {
  createContext,
  Fragment,
  useContext,
  useLayoutEffect,
  useRef,
  useState,
  type ReactNode,
} from 'react'
import type { Key } from 'react-aria-components'
import type { Instrument } from '../../api/vocabulary'
import { closeLinkName, linkOutText, openOnProviderName } from '../links/linkNames'
import { useLinkRow } from '../links/useLinkRow'
import { openOn } from '../recordings/recordingCopy'
import type { RecordingSort } from '../recordings/arrangeRecordings'
import { LOCKED, openTuneName, RETRY, retryName } from '../recordings/recordingNames'
import { RecordingSlot } from '../recordings/RecordingSlot'
import { useRecordingRow } from '../recordings/useRecordingRow'
import type { SelectionRowListProps } from '../selection/useScreenSelection'
import type { PlayOrigin } from '../player/playLog'
import type { LinkMediaRow, RecordingMediaRow } from './useTuneMedia'
import type { StorageUsage } from '../../db/meta'
import { PinnedMark } from './PinnedMark'
import {
  ActionSlot,
  LinkControlGlyph,
  RecordingControlGlyph,
  RING_ROW_HOVER,
} from '../../ui/rowGlyphs'
import type { Source } from '../../usage/events'
import { keepPress } from '../../ui/keepPress'
import { TAP_AREA_ABOVE } from '../../ui/tapArea'
import { useLatest } from '../../ui/useLatest'
import { useNewRecording } from '../capture/useNewRecording'
import { Button } from '../../ui/Button'
import { Row, type RowAction } from '../../ui/Row'
import { RowList } from '../../ui/RowList'
import { PressableRow } from '../../ui/PressableRow'
import { PlayingLevelBars } from '../../ui/PlayingLevelBars'
import { useStampedDensity } from '../../platform/density'
import { clamp } from '../../math'
import { formatDuration } from '../../text/format'
import { useEngineState, usePlaybackEngine } from '../player/PlaybackEngineProvider'
import { usePlayhead, usePlayheadClock } from '../player/playheadClock'
import { playingTime } from './tuneMediaCopy'
import { mediaKeyTunings } from './keyTunings'
import { MediaKeyTunings } from './MediaKeyTunings'

const LINE = 't-secondary inline-flex min-h-6 max-w-full items-center gap-1'

/** A row's actions by where each shows. */
export interface MediaRowActions {
  /** On hover, with a pointer. */
  hover: RowAction[]
  /** Revealed by a left swipe, on touch. */
  swipe: RowAction[]
  /** Revealed by a right swipe, on touch. */
  leading?: RowAction[]
  /** Behind a More action beside `swipe`, and beside `hover` unless `hoverMore` is given. */
  more?: RowAction[]
  /** Behind the More action beside `hover`, where it differs from the swipe's. */
  hoverMore?: RowAction[]
  /** Every action, from a right-click, Shift+F10, the menu key, or a touch hold. */
  menu: RowAction[]
}

const NO_ACTIONS: MediaRowActions = { hover: [], swipe: [], menu: [] }

// The list hears a row's tap, so it looks the row's own action up by key.
const MediaOpens = createContext<Map<Key, () => void> | null>(null)

/**
 * The rows of recordings and links, each of which answers its own tap. While the screen
 * selects, a tap toggles the row's selection instead.
 */
export function MediaList({
  label,
  children,
  selection,
  boxed = false,
}: {
  label: string
  children: ReactNode
  /** The screen's selection, which the rows join while it is on. */
  selection?: SelectionRowListProps
  /** Draws the rows in an outlined box with a line between rows, as a tune's page does. */
  boxed?: boolean
}) {
  const [opens] = useState(() => new Map<Key, () => void>())
  return (
    <MediaOpens value={opens}>
      <RowList
        label={label}
        bleed={!boxed}
        boxed={boxed}
        onAction={selection?.selectionMode === 'multiple' ? undefined : (key) => opens.get(key)?.()}
        {...selection}
      >
        {children}
      </RowList>
    </MediaOpens>
  )
}

/**
 * A detail line as plain text, which wraps rather than cut a long tune title short. Use it for a
 * row's line that opens nothing, such as while the row's own press selects or picks it. It takes
 * a line of its own, so two in a row never run together.
 */
export function PlainLine({ glyph, children }: { glyph?: ReactNode; children: string }) {
  return (
    <span className="t-secondary flex min-h-(--target) items-center gap-1">
      {glyph}
      <span className="min-w-0 break-words break-keep">{children}</span>
    </span>
  )
}

/**
 * A row's details line, such as a recording's length, state, and date. Use it for every media
 * row, so a line too long for the row wraps between its parts rather than cut the date off.
 * `children` end the line, and wrap as their own content allows. A link's row uses it with no
 * parts, so both kinds of row draw the line alike.
 */
export function MediaDetailsLine({
  parts = [],
  children,
}: {
  parts?: string[]
  children?: ReactNode
}) {
  if (parts.length === 0 && !children) return null
  return (
    <span className="t-num block break-words">
      {parts.map((part, at) => (
        <Fragment key={at}>
          {at > 0 && ' · '}
          <span className="whitespace-nowrap">{part}</span>
        </Fragment>
      ))}
      {/* The dot stays with the part before it, so no line starts with one. */}
      {children && parts.length > 0 && '\u00a0· '}
      {children}
    </span>
  )
}

/**
 * The two-line row recordings and links share: the title, its details in secondary, then a
 * trailing slot that holds a glyph for the item's state, or a control that takes its place.
 */
function MediaRow({
  id,
  kind,
  name,
  description,
  glyph,
  loaded,
  levelBars,
  title,
  pinned,
  details,
  action,
  actions,
  dimmed,
  fresh,
  onOpen,
}: {
  id: string
  /** The tune page's rows: a leading icon for the kind, and the playing row's level bars and
   * accent title. Absent elsewhere. */
  kind?: 'recording' | 'link'
  /** The row's accessible name: the lines it shows, after the action label where the row's
   * tap is the slot's action. */
  name: string
  /** What a screen reader says after the name, which the row does not show. */
  description?: string
  /** Stands for the row's own tap in the slot, where no `action` takes its place. */
  glyph?: ReactNode
  loaded: boolean
  /** The level bars a loaded row shows in place of its kind, on the tune page. */
  levelBars: ReactNode
  title: string
  pinned: boolean
  details: ReactNode
  /** A control that takes the glyph's slot, such as a recording's play or a stuck one's Retry. */
  action?: ReactNode
  actions: MediaRowActions
  dimmed?: boolean
  fresh?: boolean
  onOpen?: () => void
}) {
  const opens = useContext(MediaOpens)
  const touch = useStampedDensity() === 'touch'
  const onOpenRef = useLatest(onOpen)
  useLayoutEffect(() => {
    opens?.set(id, () => onOpenRef.current?.())
    return () => void opens?.delete(id)
  }, [opens, id, onOpenRef])
  return (
    <Row
      id={id}
      textValue={name}
      description={description}
      stacked
      leading={
        kind &&
        (loaded ? levelBars : <KindIcon className="text-secondary size-4 shrink-0" kind={kind} />)
      }
      title={title}
      accentTitle={loaded && kind !== undefined}
      titleEnd={pinned ? <PinnedMark /> : undefined}
      detail={details}
      trailing={
        action ?? (
          <ActionSlot data-media-glyph className={RING_ROW_HOVER}>
            {glyph}
          </ActionSlot>
        )
      }
      actions={touch ? actions.swipe : actions.hover}
      leadingActions={actions.leading}
      more={touch ? actions.more : (actions.hoverMore ?? actions.more)}
      menu={actions.menu}
      dimmed={dimmed}
      fresh={fresh}
      playing={loaded}
    />
  )
}

function KindIcon({ kind, className }: { kind: 'recording' | 'link'; className: string }) {
  // A recording takes the Recordings tab's icon.
  const Icon = kind === 'recording' ? AudioLines : SquareArrowOutUpRight
  return <Icon aria-hidden className={className} />
}

/** The loaded recording's level bars, which move while the engine plays. Only the loaded row
 * reads the engine, so a play or pause renders one row. */
function RecordingLevelBars() {
  const playing = useEngineState(usePlaybackEngine(), (state) => state.playing)
  return <PlayingLevelBars moving={playing} />
}

/** The loaded recording's time, counting up: 1:12 of 3:04. */
function PlayingTime({ children }: { children?: ReactNode }) {
  const engine = usePlaybackEngine()
  const clock = usePlayheadClock(engine)
  const lengthMs = useEngineState(engine, (state) => state.lengthMs)
  const elapsed = usePlayhead(clock, (ms) => formatDuration(clamp(ms, 0, lengthMs)))
  // Nothing to count until the audio has loaded.
  const parts = lengthMs > 0 ? [playingTime(elapsed, formatDuration(lengthMs))] : []
  return <MediaDetailsLine parts={parts}>{children}</MediaDetailsLine>
}

/**
 * The recording's tune, as a line that opens it. A press beside the line is the row's.
 *
 * Browsers aim a tap near a button at that button, and React Aria drops it, since the finger was
 * lifted elsewhere. Such a click goes on to the row. Only `pointerup` tells it apart: Chromium
 * moves the click's own position onto the button.
 */
function TuneLine({ title, onOpen }: { title: string; onOpen: () => void }) {
  const liftedHere = useRef(false)
  return (
    <span
      {...keepPress}
      onPointerDownCapture={() => {
        liftedHere.current = false
      }}
      onPointerUpCapture={() => {
        liftedHere.current = true
      }}
      onClickCapture={(event) => {
        const isOnLine = liftedHere.current
        liftedHere.current = false
        // A key clicks with no pointer, and so can a screen reader. Where one sends pointer events,
        // as iOS VoiceOver can, the check above judges its click like a tap.
        if (isOnLine || event.detail === 0) return
        event.stopPropagation()
        event.currentTarget.parentElement?.click()
      }}
      className="block w-fit max-w-full"
    >
      <PressableRow variant="line" aria-label={openTuneName(title)} onPress={onOpen} chevron>
        <span className="min-w-0 break-words break-keep">{title}</span>
      </PressableRow>
    </span>
  )
}

/**
 * A recording: its tap opens the recording's page, or the Plan sheet for one the plan does not
 * play, and its slot plays what this device holds and fetches what it does not.
 */
export function RecordingRow({
  row: { view, pinned, actions, error },
  instruments,
  onRetry,
  tuneNamedAbove = true,
  sort,
  onOpenTune,
  playOrigin,
  pageSource = 'tune',
  storage,
  localOnlyRows,
  selecting = false,
}: {
  row: RecordingMediaRow
  /** The instruments the musician plays, for a tune page's row: it shows the key and their
   * tunings, and the kind as its leading icon, since links share the list. Absent elsewhere. */
  instruments?: ReadonlySet<Instrument>
  onRetry: (kind: 'upload' | 'transcode') => void
  /** True where a heading above the row already names the recording's tune. */
  tuneNamedAbove?: boolean
  /** The list's sort, which picks the meta line's date. */
  sort?: RecordingSort
  /** Shows the recording's tune as a line that opens it. */
  onOpenTune?: () => void
  /** Where a play from the row counts as asked for; a tune's page by default. */
  playOrigin?: PlayOrigin
  /** Where the recording's page counts as opened from; a tune's page by default. */
  pageSource?: Source
  /** The server's storage report, read once by the list rather than by each row. */
  storage: StorageUsage | null
  /** `useLocalOnlyRows`, read once by the list. */
  localOnlyRows: ReadonlySet<string> | undefined
  /** The screen is selecting, so the row has no actions of its own. */
  selecting?: boolean
}) {
  const data = useRecordingRow(view, {
    tuneNamedAbove,
    sort,
    error,
    origin: playOrigin,
    pageSource,
    storage,
    localOnlyRows,
  })
  const fresh = useNewRecording(view.recording.id)
  const { title, control, slot, retry, origin } = data
  const meta = data.meta.join(' · ')
  const shown = instruments ? mediaKeyTunings(view.recording, instruments) : null
  const keyTunings = shown && <MediaKeyTunings shown={shown} />
  const glyph = <RecordingControlGlyph control={control} offline={data.offlineDownload} />
  return (
    <MediaRow
      id={view.recording.id}
      kind={instruments ? 'recording' : undefined}
      name={[title, meta, shown?.spoken].filter(Boolean).join(', ')}
      description={data.locked ? LOCKED : undefined}
      loaded={data.loaded}
      levelBars={<RecordingLevelBars />}
      title={title}
      pinned={pinned}
      dimmed={data.offlineDownload || data.disabled}
      fresh={fresh}
      details={
        <>
          {data.loaded && instruments ? (
            <PlayingTime>{keyTunings}</PlayingTime>
          ) : (
            <MediaDetailsLine parts={data.meta}>{keyTunings}</MediaDetailsLine>
          )}
          {/* While selecting a tap anywhere on the row toggles it, so the lines show as text. */}
          {origin && selecting ? (
            <PlainLine>{origin.site}</PlainLine>
          ) : origin ? (
            <a
              {...keepPress}
              href={origin.url}
              target="_blank"
              rel="noopener noreferrer"
              aria-label={openOn(origin.site)}
              className={`${LINE} ${TAP_AREA_ABOVE}`}
            >
              <span className="truncate">{origin.site}</span>
              <ExternalLink className="size-4 shrink-0" aria-hidden />
            </a>
          ) : null}
          {onOpenTune && view.tuneTitle && selecting ? (
            <PlainLine>{view.tuneTitle}</PlainLine>
          ) : onOpenTune && view.tuneTitle ? (
            <TuneLine title={view.tuneTitle} onOpen={onOpenTune} />
          ) : null}
          {data.error && <span className="text-danger block">{data.error}</span>}
        </>
      }
      action={
        selecting ? (
          <ActionSlot data-media-glyph>{control === 'none' ? null : glyph}</ActionSlot>
        ) : retry ? (
          <ActionSlot {...keepPress} worded>
            <Button label={RETRY} name={retryName(retry, title)} onPress={() => onRetry(retry)} />
          </ActionSlot>
        ) : (
          <RecordingSlot
            control={control}
            offline={data.offlineDownload}
            title={title}
            onPress={slot}
            keepFromRow
            data-media-glyph
          />
        )
      }
      actions={selecting ? NO_ACTIONS : actions}
      onOpen={data.open}
    />
  )
}

/** A link to the tune elsewhere: it plays in the dock when it can, else opens its site. */
export function LinkRow({
  row: { link, pinned, actions },
  instruments,
}: {
  row: LinkMediaRow
  /** The instruments the musician plays, whose tunings the row shows. */
  instruments: ReadonlySet<Instrument>
}) {
  const { title, provider, control, href, reportOpened, loaded, open } = useLinkRow(link)
  const actionLabel =
    control === 'close' ? closeLinkName(title) : open ? `${open.openName} ${title}` : title
  const shown = mediaKeyTunings(link, instruments)
  return (
    <MediaRow
      id={link.id}
      kind="link"
      name={[actionLabel, shown?.spoken, href ? linkOutText(provider) : provider]
        .filter(Boolean)
        .join(', ')}
      glyph={<LinkControlGlyph control={control} />}
      loaded={loaded}
      levelBars={<PlayingLevelBars moving={control === 'close'} />}
      title={title}
      pinned={pinned}
      details={
        <>
          <MediaDetailsLine>{shown && <MediaKeyTunings shown={shown} />}</MediaDetailsLine>
          {href ? (
            <a
              {...keepPress}
              onClick={(event) => {
                keepPress.onClick(event)
                reportOpened()
              }}
              href={href}
              target="_blank"
              rel="noreferrer"
              aria-label={openOnProviderName(title, provider)}
              className={`${LINE} text-primary ${TAP_AREA_ABOVE}`}
            >
              {linkOutText(provider)}
              <ArrowUpRight className="size-4 shrink-0" aria-hidden />
            </a>
          ) : (
            <span className={LINE}>{provider}</span>
          )}
        </>
      }
      actions={actions}
      onOpen={open?.onOpen}
    />
  )
}
