import type { LinkControl } from '../links/linkControl'

/** A button in the row under a tune's title. */
export type TuneAction = 'play' | 'pause' | 'stop' | 'open' | 'practice'

/** What the tune's main button acts on, as the player holds it now. */
export type TuneMainSource =
  { kind: 'recording'; loaded: boolean; playing: boolean } | { kind: 'link'; control: LinkControl }

export interface TuneActionState {
  /** Null when the tune has nothing that plays or opens. */
  main: TuneMainSource | null
  /** True when a recording can open in Practice: one the plan plays, with its audio here. */
  practiceable: boolean
}

/**
 * The buttons under a tune's title, in order. The main button names what a press does: audio
 * that can pause pauses, an embed that cannot pause stops, and a link no embed plays opens on
 * its own site. Practice needs a recording, so a tune of links alone never offers it.
 */
export function tuneActions({ main, practiceable }: TuneActionState): TuneAction[] {
  const actions: TuneAction[] = []
  if (main?.kind === 'recording') actions.push(main.loaded && main.playing ? 'pause' : 'play')
  if (main?.kind === 'link') {
    if (main.control === 'play') actions.push('play')
    else if (main.control === 'close') actions.push('stop')
    else if (main.control === 'open') actions.push('open')
  }
  if (practiceable) actions.push('practice')
  return actions
}
