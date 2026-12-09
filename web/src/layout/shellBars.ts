import { createCountedChoice } from '../ui/countedChoice'

/**
 * What the phone shell shows at the foot of the screen: the tab bar, a screen's selection bar
 * in its place, or no bar, for an edit mode such as Trim that takes the whole screen.
 */
export type ShellBars = 'tabs' | 'selection' | 'none'

// A whole-screen edit mode hides the bars even over a selection.
const shellBars = createCountedChoice<Exclude<ShellBars, 'tabs'>>(['none', 'selection'])

/**
 * Asks the shell for `bars` while `active` and mounted: `selection` swaps the tab bar for the
 * selection bar, and `none` also hides the now-playing bar, floating or docked.
 */
export function useHoldShellBars(bars: Exclude<ShellBars, 'tabs'>, active = true): void {
  shellBars.useHold(bars, active)
}

/** Which bars the shell shows now. */
export function useShellBars(): ShellBars {
  return shellBars.useChosen() ?? 'tabs'
}
