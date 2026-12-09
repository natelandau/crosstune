import { useEffect, useSyncExternalStore } from 'react'

const choices = new Set<{ reset: () => void }>()

/** A value several screens can ask for at once, read the same way from anywhere. */
export interface CountedChoice<T extends string> {
  /** Asks for `value` while `active` and this holder stays mounted. */
  useHold: (value: T, active: boolean) => void
  /** The first value in the order given that any holder asks for, else null. */
  useChosen: () => T | null
}

/**
 * Makes a choice that several screens can hold at once, such as the bar the shell shows in
 * place of its tab bar. `order` ranks the values, the strongest first. Counting each value's
 * holders keeps it chosen while an exiting screen and its successor are briefly both mounted.
 */
export function createCountedChoice<T extends string>(order: readonly T[]): CountedChoice<T> {
  const holders = new Map<T, number>()
  const listeners = new Set<() => void>()
  const notify = () => {
    for (const listener of listeners) listener()
  }
  const subscribe = (onChange: () => void) => {
    listeners.add(onChange)
    return () => listeners.delete(onChange)
  }
  const add = (value: T, by: number) => {
    holders.set(value, (holders.get(value) ?? 0) + by)
    notify()
  }
  choices.add({
    reset: () => {
      holders.clear()
      notify()
    },
  })

  function useHold(value: T, active: boolean): void {
    useEffect(() => {
      if (!active) return
      add(value, 1)
      return () => add(value, -1)
    }, [value, active])
  }

  function useChosen(): T | null {
    return useSyncExternalStore(
      subscribe,
      () => order.find((value) => (holders.get(value) ?? 0) > 0) ?? null,
    )
  }

  return { useHold, useChosen }
}

/** Lets go of every choice, so no test inherits one another test left held. */
export function resetCountedChoicesForTest(): void {
  for (const choice of choices) choice.reset()
}
