import { act } from '@testing-library/react'
import { onTestFinished, vi } from 'vitest'
import { page } from 'vitest/browser'
import { tipCopy, type TipInput } from '../features/tips/tipCopy'
import { tipStorageKey } from '../features/tips/tips'
import type { TipName } from '../usage/events'
import { motionFrames } from './motionClock'

/** Long enough for any tip card's entrance or exit, or a row's slide, to finish, in ms. */
export const MOTION_MS = 1500

/** Makes the primary pointer a finger or a mouse, as `(pointer: coarse)` reports it. */
export function stubPrimaryPointer(input: TipInput): void {
  const original = window.matchMedia
  window.matchMedia = (query: string) =>
    query === '(pointer: coarse)'
      ? ({ matches: input === 'touch', media: query } as MediaQueryList)
      : original.call(window, query)
  onTestFinished(() => {
    window.matchMedia = original
  })
}

/**
 * The card of tip `name`, found by its title as worded for `input`. Not the live region, which
 * announces only the title for a tip without a line.
 */
export const card = (name: TipName, input: TipInput = 'mouse') =>
  page.getByText(tipCopy(name, input).title, { exact: true }).and(page.getByRole('paragraph'))

/** Moves a held Motion clock on by `ms`. */
export const frames = (ms = MOTION_MS) => act(async () => motionFrames(ms))

/** Moves fake timers on by `ms`. */
export const wait = (ms: number) => act(async () => vi.advanceTimersByTime(ms))

/** The tips the store of `userId` has ended for good, which never show again. */
export const doneTips = (userId: string): string[] =>
  (
    JSON.parse(localStorage.getItem(tipStorageKey(userId)) ?? '{"done":[]}') as {
      done: string[]
    }
  ).done

/** Ends tips `names` for good in the store of `userId`, so a test's own tip gets the one place. */
export function markTipsDone(userId: string, names: TipName[]): void {
  localStorage.setItem(tipStorageKey(userId), JSON.stringify({ unlocked: [], done: names }))
}
