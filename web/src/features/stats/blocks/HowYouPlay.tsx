import { SlidersHorizontal } from 'lucide-react'
import { useId, useMemo, useRef, useState } from 'react'
// eslint-disable-next-line no-restricted-imports -- Chart blocks
import { ToggleButton as AriaToggleButton } from 'react-aria-components'
import { KeyPill } from '../../../ui/KeyPill'
import { PRESS } from '../../../ui/press'
import { useResetOnChange } from '../../../ui/useResetOnChange'
import { providerLabel } from '../../links/display'
import { statsTunePath } from '../../settings/settingsPaths'
import {
  byPitchShift,
  countPlays,
  countTimes,
  formatTimePlaying,
  HOW_YOU_PLAY_HEADER,
  HOW_YOU_PLAY_LINE,
  howYouPlayHeadline,
  howYouPlayTiles,
  loopName,
  openedOutside,
  PLAY_TILE_LABELS,
  rankedRowLabel,
  skippedOf,
  speedChange,
  speedRange,
  SUMMARY_SEPARATOR,
  type PlayTile,
  type PlayTileKind,
} from '../copy'
import { STATS_CARD_TINT_VALUES, STATS_COLOR_VALUES } from '../measures'
import { periodKey } from '../period'
import type { Period, PlayStats, StatsTune } from '../types'
import { DrawInContext, useDrawIn, useFadeInOnMount } from '../useDrawIn'
import { RankedRow, type RankedRowProps } from './RankedRow'
import { StatsCard } from './StatsCard'
import { tuneKeyMark } from './tuneKeyMark'

const BAR_COLOR = STATS_COLOR_VALUES.time_playing
const TILE_TINT = STATS_CARD_TINT_VALUES.time_playing
// The Speed list's track runs from half speed to full speed.
const SPEED_TRACK_FLOOR = 50
const SPEED_TRACK_SPAN = 50

/** One row of an open list, keyed for React. */
type ListRow = RankedRowProps & { id: string }

/** A list's rows, and the line under them, if any. */
interface TileList {
  rows: ListRow[]
  note: string | null
}

/** A list row in the time-playing color, read aloud as its name and value. */
function listRow(
  row: Pick<ListRow, 'id' | 'mark' | 'name' | 'value' | 'fraction' | 'action'>,
): ListRow {
  return { ...row, barColor: BAR_COLOR, label: rankedRowLabel(row.name, row.value) }
}

function tileList(rows: ListRow[], note: string | null = null): TileList {
  return { rows, note }
}

function speedShare(percent: number): number {
  return (percent - SPEED_TRACK_FLOOR) / SPEED_TRACK_SPAN
}

/**
 * The rows of the list `kind` opens. Speed places each row's range on a track from half speed to
 * full speed; every other list scales its rows to the list's top row.
 */
function listOf(
  kind: PlayTileKind,
  play: PlayStats,
  tunesById: ReadonlyMap<string, StatsTune>,
): TileList {
  const title = (tuneId: string) => tunesById.get(tuneId)?.title ?? ''
  const tuneRow = (tuneId: string, value: string, fraction: number): ListRow =>
    listRow({
      id: tuneId,
      mark: tuneKeyMark(tunesById.get(tuneId)),
      name: title(tuneId),
      value,
      fraction,
      action: { to: statsTunePath(tuneId) },
    })
  switch (kind) {
    case 'speed':
      return tileList(
        (play.speed?.rows ?? []).map((row) => {
          const low = Math.min(row.first_percent, row.latest_percent)
          const high = Math.max(row.first_percent, row.latest_percent)
          return {
            ...tuneRow(row.tune_id, speedRange(row.first_percent, row.latest_percent), 0),
            fraction: speedShare(high),
            fractionStart: speedShare(low),
            label: rankedRowLabel(
              title(row.tune_id),
              speedChange(row.first_percent, row.latest_percent),
            ),
          }
        }),
      )
    case 'loops': {
      const rows = play.loops?.rows ?? []
      const top = rows[0]?.ms ?? 0
      return tileList(
        rows.map((row) => {
          const loop = loopName(row.label, row.start_ms, row.end_ms)
          return listRow({
            id: row.loop_id,
            name: row.tune_id ? `${loop}${SUMMARY_SEPARATOR}${title(row.tune_id)}` : loop,
            value: formatTimePlaying(row.ms),
            fraction: row.ms / top,
            action: row.tune_id ? { to: statsTunePath(row.tune_id) } : undefined,
          })
        }),
      )
    }
    case 'keys': {
      const rows = play.keys?.rows ?? []
      const top = rows[0]?.ms ?? 0
      return tileList(
        rows.map((row) =>
          listRow({
            id: row.key,
            mark: <KeyPill value={row.key} compact />,
            name:
              row.shifted_ms > 0
                ? `${row.key}${SUMMARY_SEPARATOR}${byPitchShift(row.shifted_ms)}`
                : row.key,
            value: formatTimePlaying(row.ms),
            fraction: row.ms / top,
          }),
        ),
      )
    }
    case 'isolate': {
      const rows = play.isolate?.rows ?? []
      const top = rows[0]?.sessions ?? 0
      return tileList(
        rows.map((row) => tuneRow(row.tune_id, countTimes(row.sessions), row.sessions / top)),
      )
    }
    case 'links': {
      const rows = play.links?.rows ?? []
      const top = rows[0]?.plays ?? 0
      const opened = play.links?.opened_externally ?? 0
      return tileList(
        rows.map((row) =>
          listRow({
            id: row.service,
            name: providerLabel({ provider: row.service }),
            value: countPlays(row.plays),
            fraction: row.plays / top,
          }),
        ),
        opened > 0 ? openedOutside(opened) : null,
      )
    }
    case 'skipped': {
      const rows = play.skipped?.rows ?? []
      const top = rows[0]?.skipped ?? 0
      return tileList(
        rows.map((row) =>
          tuneRow(row.tune_id, skippedOf(row.skipped, row.plays), row.skipped / top),
        ),
      )
    }
  }
}

/**
 * How the musician used the player in the period: a tile for each tool they used, each with a
 * label, a value, and a line of detail. Pressing a tile opens its ranked list under the tiles,
 * and pressing it again or another tile closes it. Nothing is open when the card shows or the
 * period changes. Render it only when `hasPlayTiles` is true.
 */
export function HowYouPlay({
  play,
  tunesById,
  period,
}: {
  play: PlayStats
  tunesById: ReadonlyMap<string, StatsTune>
  period: Period
}) {
  const [open, setOpen] = useState<PlayTileKind | null>(null)
  useResetOnChange(periodKey(period), () => setOpen(null))
  const tiles = useMemo(
    () =>
      howYouPlayTiles(play, (tuneId) => tunesById.get(tuneId)?.title ?? null).map((tile) => ({
        tile,
        list: listOf(tile.kind, play, tunesById),
      })),
    [play, tunesById],
  )
  // A tile the new data no longer shows, or whose list has emptied, closes its list.
  const openList = tiles.find(({ tile, list }) => tile.kind === open && list.rows.length > 0)
  const openKind = openList?.tile.kind ?? null
  return (
    <StatsCard
      icon={SlidersHorizontal}
      color="time_playing"
      title={HOW_YOU_PLAY_HEADER}
      headline={howYouPlayHeadline(play) ?? undefined}
      secondary={HOW_YOU_PLAY_LINE}
    >
      <ul className="@stats-columns:grid-cols-3 grid grid-cols-2 gap-2">
        {tiles.map(({ tile, list }) => (
          <li key={tile.kind} className="min-w-0">
            <Tile
              tile={tile}
              selected={tile.kind === openKind}
              // A tile with no rows to list opens nothing, so it is not a control.
              onToggle={
                list.rows.length > 0
                  ? () => setOpen(tile.kind === openKind ? null : tile.kind)
                  : undefined
              }
            />
          </li>
        ))}
      </ul>
      {openList && <OpenList key={openList.tile.kind} list={openList.list} />}
    </StatsCard>
  )
}

const TILE_LAYOUT = 'flex h-full w-full flex-col gap-1 rounded-(--radius) p-3 text-start'

/** A tile's label, value, and detail; a toggle button when `onToggle` is given. */
function Tile({
  tile,
  selected,
  onToggle,
}: {
  tile: PlayTile
  selected: boolean
  onToggle?: () => void
}) {
  const id = useId()
  const body = (
    <>
      {/* Text on the tint is primary: secondary text falls under 4.5:1 there. */}
      <span id={`${id}-label`} className="t-caption text-primary">
        {PLAY_TILE_LABELS[tile.kind]}
      </span>
      <span id={`${id}-value`} className="t-heading t-num">
        {tile.value}
      </span>
      {tile.detail && (
        <span id={`${id}-detail`} className="t-caption text-primary">
          {tile.detail}
        </span>
      )}
    </>
  )
  if (!onToggle) {
    return (
      <div className={TILE_LAYOUT} style={{ background: TILE_TINT }}>
        {body}
      </div>
    )
  }
  return (
    <AriaToggleButton
      isSelected={selected}
      onChange={onToggle}
      aria-labelledby={[`${id}-label`, `${id}-value`, tile.detail && `${id}-detail`]
        .filter(Boolean)
        .join(' ')}
      className={`${TILE_LAYOUT} ${PRESS}`}
      // The selection ring is an inset shadow, so the outline stays free for the focus ring.
      style={{
        background: TILE_TINT,
        boxShadow: selected ? `inset 0 0 0 var(--selection-ring-width) ${BAR_COLOR}` : undefined,
      }}
    >
      {body}
    </AriaToggleButton>
  )
}

/**
 * A tile's ranked list, whose bars draw in as it opens, or which fades in under reduced motion.
 * Key it by its tile, so each list opens fresh.
 */
function OpenList({ list }: { list: TileList }) {
  const holderRef = useRef<HTMLDivElement>(null)
  const drawIn = useDrawIn(holderRef)
  useFadeInOnMount(holderRef)
  return (
    <DrawInContext value={drawIn}>
      <div ref={holderRef}>
        <ul className="-mx-2 flex flex-col">
          {list.rows.map(({ id, ...row }) => (
            <RankedRow key={id} {...row} />
          ))}
        </ul>
        {list.note && <p className="t-caption text-secondary pt-2">{list.note}</p>}
      </div>
    </DrawInContext>
  )
}
