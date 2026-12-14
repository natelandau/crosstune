import {
  Archive,
  ArrowLeft,
  ArrowUpDown,
  GripVertical,
  ArrowLeftRight,
  MousePointerClick,
  Repeat,
  SlidersHorizontal,
  type LucideIcon,
} from 'lucide-react'
import { useState } from 'react'
import type { TipName } from '../../usage/events'
import { SHOW_ARCHIVED } from '../catalog/catalogCopy'
import { NEW_LOOP } from '../practice/practiceCopy'

/** The primary pointer a tip's words are written for: a finger, or a mouse or trackpad. */
export type TipInput = 'touch' | 'mouse'

/** What a tip shows for one kind of pointer. The icon follows the input, as the words do. */
interface TipText {
  icon: LucideIcon
  title: string
  line?: string
}

const ARCHIVED_TUNES: TipText = {
  icon: Archive,
  title: 'Archived tunes are hidden',
  line: `To see them again, turn on ${SHOW_ARCHIVED} in the filters.`,
}

// Shown only to touch: a pointer gets Play First and More on hover instead, so no screen claims
// this tip for a mouse.
const RECORDING_ACTIONS: TipText = {
  icon: ArrowLeftRight,
  title: 'Swipe for more',
  line: 'Swipe a recording or link to the left to remove or share it, or to the right to play it first.',
}

const COPY: Record<TipInput, Record<TipName, TipText>> = {
  touch: {
    tune_actions: {
      icon: ArrowLeft,
      title: 'Swipe for more',
      line: 'Swipe a tune to the left to edit or archive it.',
    },
    list_order: {
      icon: ArrowUpDown,
      title: 'Change the order',
      line: 'Press and hold a tune, then drag it to a new place.',
    },
    loops: {
      icon: Repeat,
      title: 'Make a loop',
      line: `Scroll the waveform to where the loop starts, then tap ${NEW_LOOP}.`,
    },
    archived_tunes: ARCHIVED_TUNES,
    tune_details: {
      icon: SlidersHorizontal,
      title: 'Tap a detail to change it.',
    },
    recording_actions: RECORDING_ACTIONS,
  },
  mouse: {
    tune_actions: {
      icon: MousePointerClick,
      title: 'More for each tune',
      line: 'Right-click a tune to edit or archive it.',
    },
    list_order: {
      icon: GripVertical,
      title: 'Change the order',
      line: 'Drag a tune to a new place.',
    },
    loops: {
      icon: Repeat,
      title: 'Make a loop',
      line: `Scroll the waveform to where the loop starts, then click ${NEW_LOOP}.`,
    },
    archived_tunes: ARCHIVED_TUNES,
    tune_details: {
      icon: SlidersHorizontal,
      title: 'Click a detail to change it.',
    },
    recording_actions: RECORDING_ACTIONS,
  },
}

/** The icon, title, and any line of tip `name`, for the pointer the person uses. */
export function tipCopy(name: TipName, input: TipInput): TipText {
  return COPY[input][name]
}

/** The media query true when the primary pointer is a finger. */
const TOUCH_POINTER_QUERY = '(pointer: coarse)'

function readTipInput(): TipInput {
  return window.matchMedia(TOUCH_POINTER_QUERY).matches ? 'touch' : 'mouse'
}

/**
 * Read the primary pointer once each time a tip shows, so its card's words and what a screen
 * draws beside the card agree for the whole showing. `useTip` reads it as its `input`. Null while
 * the tip is gone.
 * @param present Whether the tip shows or is still leaving.
 */
export function useShowingTipInput(present: boolean): TipInput | null {
  const [input, setInput] = useState<TipInput | null>(null)
  if (present && input === null) setInput(readTipInput())
  if (!present && input !== null) setInput(null)
  return input
}
