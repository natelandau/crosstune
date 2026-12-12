import { useLayoutEffect, useRef, type ReactNode } from 'react'
import { SHUFFLE } from '../lists/listPlayCopy'
import { hasShuffleAndRepeat, type RepeatMode } from './playQueue'
import { NEXT_TUNE, PREVIOUS_TUNE, REPEAT_LIST, REPEAT_OFF, REPEAT_TUNE } from './playerCopy'
import { usePlaybackQueue, type ActiveQueue, type PlaybackQueue } from './usePlaybackQueue'
import { IconButton } from '../../ui/IconButton'
import { isFocusLost } from '../../ui/paneFocus'
import { useLatest } from '../../ui/useLatest'
import { RepeatToggleGlyph, ShuffleToggleGlyph, TuneStepGlyph } from '../../ui/player/queueGlyphs'

const REPEAT_NAME: Record<RepeatMode, string> = {
  off: REPEAT_OFF,
  list: REPEAT_LIST,
  one: REPEAT_TUNE,
}

interface Control {
  id: string
  /** The control's drawn glyph. */
  glyph?: ReactNode
  label: string
  /** Set for a toggle: whether it is on. */
  pressed?: boolean
  /** The control has nowhere to go, such as Next Tune on the last tune with repeat off. */
  unavailable?: boolean
  onPress: () => void
}

/**
 * Shuffle, Previous tune, Next tune, and Repeat for the queue that plays, in the dock's bar.
 * Shuffle and Repeat show only for a list, and only while `hasRoomForListToggles`; the full
 * player keeps them. Nothing shows while no queue plays.
 */
export function QueueControls({ hasRoomForListToggles }: { hasRoomForListToggles: boolean }) {
  const playback = usePlaybackQueue()
  const { active } = playback
  const toggles = hasRoomForListToggles && !!active && hasShuffleAndRepeat(active.source.kind)
  const rootRef = useRef<HTMLDivElement>(null)
  const focusLeftWithControlRef = useRef(false)
  // A control that leaves while the bar stays, such as Shuffle as the bar narrows, hands its
  // focus to Next Tune, the nearest control that stays, so focus never drops to the page.
  useLayoutEffect(() => {
    if (!focusLeftWithControlRef.current) return
    focusLeftWithControlRef.current = false
    if (isFocusLost())
      rootRef.current?.querySelector<HTMLElement>('[data-focus-key="next"]')?.focus()
  })
  if (!active) return null
  const { shuffle, repeat } = listToggles(playback, active, false)
  const controls: Control[] = [
    ...(toggles ? [shuffle] : []),
    {
      id: 'previous',
      glyph: <TuneStepGlyph direction="previous" />,
      label: PREVIOUS_TUNE,
      unavailable: !active.canGoPrevious,
      onPress: playback.previous,
    },
    {
      id: 'next',
      glyph: <TuneStepGlyph direction="next" />,
      label: NEXT_TUNE,
      unavailable: !active.canGoNext,
      onPress: playback.next,
    },
    ...(toggles ? [repeat] : []),
  ]
  return (
    <div ref={rootRef} data-queue-controls className="flex shrink-0 items-center">
      {controls.map((control) => (
        <QueueButton
          key={control.id}
          control={control}
          large={false}
          onLeaveWithFocus={() => {
            focusLeftWithControlRef.current = true
          }}
        />
      ))}
    </div>
  )
}

/**
 * Shuffle or Repeat for the list that plays, for a screen that places them itself, such as
 * either side of the full player's transport. Nothing while a tune plays.
 */
export function ListToggle({ kind }: { kind: 'shuffle' | 'repeat' }) {
  const playback = usePlaybackQueue()
  const { active } = playback
  if (!active || !hasShuffleAndRepeat(active.source.kind)) return null
  return <QueueButton control={listToggles(playback, active, true)[kind]} large />
}

/** The list's toggles, `large` for the full player's transport rather than the dock's bar. */
function listToggles(
  playback: PlaybackQueue,
  active: ActiveQueue,
  large: boolean,
): { shuffle: Control; repeat: Control } {
  const size = large ? 'large44' : 'regular'
  return {
    shuffle: {
      id: 'shuffle',
      glyph: <ShuffleToggleGlyph size={size} />,
      label: SHUFFLE,
      pressed: active.shuffled,
      onPress: playback.toggleShuffle,
    },
    repeat: {
      // Keyed apart from its name, which changes with the mode, so focus stays on it.
      id: 'repeat',
      glyph: <RepeatToggleGlyph mode={active.repeat} size={size} />,
      label: REPEAT_NAME[active.repeat],
      pressed: active.repeat !== 'off',
      onPress: playback.cycleRepeat,
    },
  }
}

function QueueButton({
  control,
  large,
  onLeaveWithFocus,
}: {
  control: Control
  large: boolean
  /** Called as the button leaves the page while it holds focus. */
  onLeaveWithFocus?: () => void
}) {
  const { id, glyph, label, pressed, unavailable, onPress } = control
  const buttonRef = useRef<HTMLButtonElement>(null)
  const onLeaveWithFocusRef = useLatest(onLeaveWithFocus)
  // A removed button's layout cleanup runs before it leaves the page, while it still has focus.
  useLayoutEffect(
    () => () => {
      if (buttonRef.current?.contains(document.activeElement)) onLeaveWithFocusRef.current?.()
    },
    [onLeaveWithFocusRef],
  )
  return (
    <IconButton
      ref={buttonRef}
      data-focus-key={id}
      // OnDot is absolutely placed under the glyph, anchored to the button's `relative`
      // (TAP_AREA), so it does not move the glyph.
      glyph={
        <>
          {glyph}
          {pressed && <OnDot large={large} />}
        </>
      }
      label={label}
      size={large ? 'large44' : undefined}
      variant={pressed === undefined ? 'plain' : 'toggle'}
      isSelected={pressed}
      // Focusable while off, so a step to the last tune leaves focus on Next Tune.
      aria-disabled={unavailable}
      onChange={pressed === undefined ? undefined : () => onPress()}
      onPress={pressed === undefined ? onPress : undefined}
    />
  )
}

/** Marks a toggle that is on, under its glyph, so on and off differ by more than color. */
function OnDot({ large }: { large: boolean }) {
  // A bar's button has less room under its glyph, so the dot sits nearer its edge.
  const inset = large ? 'bottom-1' : 'bottom-0.5'
  return (
    <span
      aria-hidden
      data-on-dot
      className={`absolute ${inset} left-1/2 size-1 -translate-x-1/2 rounded-full bg-current`}
    />
  )
}
