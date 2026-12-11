import type { ReactNode } from 'react'
import { IconButton } from '../IconButton'
import { TransportMark } from '../rowGlyphs'
import {
  NextTuneGlyph,
  PreviousTuneGlyph,
  SkipBack15Glyph,
  SkipForward15Glyph,
  TrimEndGlyph,
  TrimStartGlyph,
} from './glyphs'

export const SKIP_BACK = 'Skip Back 15 Seconds'
export const SKIP_FORWARD = 'Skip Forward 15 Seconds'
/** The same interval the Apple player skips by. */
export const SKIP_MS = 15_000
export const GO_TO_START = 'Go to Start'
export const GO_TO_END = 'Go to End'
export const PREVIOUS_TUNE = 'Previous Tune'
export const NEXT_TUNE = 'Next Tune'

/**
 * The controls beside play: 15-second skips, Trim's jumps to its start and end handles, or steps
 * to the previous and next tune, each disabled when it has nowhere to go.
 */
export type TransportSides =
  | { sides: 'skip15'; onSkip: (deltaMs: number) => void }
  | { sides: 'trimEdges'; onGoToStart: () => void; onGoToEnd: () => void }
  | {
      sides: 'tunes'
      onPrevious: () => void
      onNext: () => void
      canGoPrevious: boolean
      canGoNext: boolean
    }

interface Side {
  label: string
  onPress: () => void
  glyph?: ReactNode
  icon?: typeof TrimStartGlyph
  /** The side cannot act whatever the transport's state, such as Next Tune on the last tune. */
  unavailable?: boolean
}

// Sized off the large control size, so play, then the skips, then the tool circles step
// down in one proportion at every density.
const SKIP_GLYPH_SIZE = 'size-[calc(var(--size-large)*11/12)]'

function sideControls(props: TransportSides): [Side, Side] {
  if (props.sides === 'skip15') {
    return [
      {
        glyph: <SkipBack15Glyph className={SKIP_GLYPH_SIZE} />,
        label: SKIP_BACK,
        onPress: () => props.onSkip(-SKIP_MS),
      },
      {
        glyph: <SkipForward15Glyph className={SKIP_GLYPH_SIZE} />,
        label: SKIP_FORWARD,
        onPress: () => props.onSkip(SKIP_MS),
      },
    ]
  }
  if (props.sides === 'tunes') {
    return [
      {
        glyph: <PreviousTuneGlyph className={SKIP_GLYPH_SIZE} />,
        label: PREVIOUS_TUNE,
        onPress: props.onPrevious,
        unavailable: !props.canGoPrevious,
      },
      {
        glyph: <NextTuneGlyph className={SKIP_GLYPH_SIZE} />,
        label: NEXT_TUNE,
        onPress: props.onNext,
        unavailable: !props.canGoNext,
      },
    ]
  }
  return [
    { icon: TrimStartGlyph, label: GO_TO_START, onPress: props.onGoToStart },
    { icon: TrimEndGlyph, label: GO_TO_END, onPress: props.onGoToEnd },
  ]
}

/** Play and pause, left out for a player whose own controls play and pause, such as an embed. */
export type TransportPlay =
  | {
      playing: boolean
      /** Play's name while paused or playing, such as Pause, Play, or Play Selection. */
      playLabel: string
      onTogglePlay: () => void
    }
  | { playing?: undefined; playLabel?: undefined; onTogglePlay?: undefined }

/**
 * The player's transport on every screen where the player is the screen: a control on each side
 * of a large play and pause. Each mode picks its side controls and play's name; the shape and
 * order stay the same everywhere.
 *
 * `disabledStaysFocusable` makes the controls aria-disabled rather than disabled, for a screen
 * that must keep focus on the transport while it waits, so focus never drops to the page.
 */
export function Transport({
  playing,
  playLabel,
  disabled,
  disabledStaysFocusable = false,
  onTogglePlay,
  ...sides
}: {
  disabled: boolean
  disabledStaysFocusable?: boolean
} & TransportPlay &
  TransportSides) {
  const [back, forward] = sideControls(sides)
  const disabledPropsFor = (off: boolean) =>
    disabledStaysFocusable ? { 'aria-disabled': off } : { isDisabled: off }
  const disabledProps = disabledPropsFor(disabled)
  // A tune that cannot play can still be stepped past.
  const sidesDisabled = sides.sides !== 'tunes' && disabled
  return (
    // On a narrow screen, such as a zoomed-in phone, the gaps close up first, then the buttons
    // step down a size, so the skips never leave the screen.
    <div className="@container/transport w-full">
      <div
        data-player-transport
        className={`mx-auto flex max-w-[calc(var(--size-large)*5.5)] items-center ${
          onTogglePlay ? 'justify-between gap-1' : 'justify-center gap-6'
        }`}
      >
        <IconButton
          size="transport"
          glyph={back.glyph}
          icon={back.icon}
          label={back.label}
          data-focus-key="back"
          {...disabledPropsFor(sidesDisabled || back.unavailable === true)}
          onPress={back.onPress}
        />
        {onTogglePlay && (
          <IconButton
            size="feature"
            glyph={
              <TransportMark
                shape={playing ? 'pause' : 'play'}
                className="size-[calc(var(--size-large)*7/6)] @max-[13rem]/transport:size-11"
              />
            }
            label={playLabel}
            data-focus-key="play"
            {...disabledProps}
            onPress={onTogglePlay}
          />
        )}
        <IconButton
          size="transport"
          glyph={forward.glyph}
          icon={forward.icon}
          label={forward.label}
          data-focus-key="forward"
          {...disabledPropsFor(sidesDisabled || forward.unavailable === true)}
          onPress={forward.onPress}
        />
      </div>
    </div>
  )
}
