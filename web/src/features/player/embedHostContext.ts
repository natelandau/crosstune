import { createContext, useContext } from 'react'
import type { Embed } from './embed'

/**
 * What a reserved box sits in. `page`: the page, under every sheet, dialog, and popover.
 * `overlay`: a sheet, over the page and its scrim.
 */
export type EmbedLayer = 'page' | 'overlay'

/** A box that asks the host to place the embed's frame over it. */
export interface EmbedReservation {
  box: HTMLElement
  embed: Embed
  title: string
  layer: EmbedLayer
}

export interface EmbedHost {
  /** Places the frame over `reservation`'s box until the returned call. */
  reserve: (reservation: EmbedReservation) => () => void
  /** Follows the box frame by frame until it stops moving, for a box that an animation moves. */
  follow: () => void
}

export const EmbedHostContext = createContext<EmbedHost | null>(null)

const STILL = () => {}

/** What a sheet calls as it starts to rise or fall, so the frame it holds rides along. */
export function useFollowEmbed(): () => void {
  return useContext(EmbedHostContext)?.follow ?? STILL
}
