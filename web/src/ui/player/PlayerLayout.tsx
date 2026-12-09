import type { ReactNode } from 'react'
import { useFrame } from '../../platform/frame'

export type PlayerMode = 'listen' | 'loops' | 'trim' | 'split'

/**
 * Lays out every screen where the player is the screen, so each one stacks its parts in one
 * order: header, stage, readout, the repeating line, transport, then tools. On the phone the
 * tools sit at the foot of the screen, above the app's tab bar, within thumb reach; elsewhere
 * they follow the transport. `mode` names the screen; Trim and Split hold the screen's height
 * and scroll their body under the header.
 */
export function PlayerLayout({
  mode,
  header,
  stage,
  readout,
  repeating,
  reservesRepeating = false,
  transport,
  tools,
}: {
  mode: PlayerMode
  header?: ReactNode
  /** The waveforms, and whatever sits over them. */
  stage: ReactNode
  /** The times under the stage. */
  readout?: ReactNode
  /** The line that names a repeating loop. */
  repeating?: ReactNode
  /** Keeps the repeating line's room while nothing repeats, so a loop starting moves nothing. */
  reservesRepeating?: boolean
  transport: ReactNode
  tools?: ReactNode
}) {
  const pinsTools = useFrame() === 'phone'
  const isEditMode = mode === 'trim' || mode === 'split'
  const body = (
    <>
      {stage}
      {readout}
      {(reservesRepeating || repeating !== undefined) && (
        <div
          data-player-repeating
          className="flex min-h-(--size-regular) items-center justify-center"
        >
          {repeating}
        </div>
      )}
      {/* Off the phone, one centered block with room between the transport and the tools. The
          wrapper stays on the phone too, so a frame change keeps the tools and an open panel
          mounted. */}
      <div className={pinsTools ? 'contents' : 'mx-auto flex w-full max-w-sm flex-col gap-8'}>
        {transport}
        {tools !== undefined && (
          <div data-player-tools className={pinsTools ? 'mt-auto pt-3' : ''}>
            {tools}
          </div>
        )}
      </div>
    </>
  )
  return (
    <div
      data-player-layout={mode}
      className={`flex min-h-0 flex-1 flex-col ${isEditMode ? '' : 'gap-3'}`}
    >
      {header}
      {/* An edit mode holds the screen's height, so its body scrolls under the header. */}
      {isEditMode ? (
        <div className="flex min-h-0 flex-1 flex-col gap-5 overflow-y-auto px-4 py-2">{body}</div>
      ) : (
        body
      )}
    </div>
  )
}
