import type { ReactNode } from 'react'
import { useFrame } from '../../platform/frame'

export type PlayerMode = 'listen' | 'loops' | 'trim' | 'split'

/**
 * Lays out every screen where the player is the screen, so each one stacks its parts in one
 * order: header, stage, readout, transport, then tools. In Listen and loop mode the stage and
 * readout take the height the transport and tools leave, so on a screen that fills the pane the
 * transport and tools hold one place in both, above the app's tab bar on the phone. `mode`
 * names the screen; Trim and Split hold the screen's height and scroll their body under the
 * header.
 */
export function PlayerLayout({
  mode,
  header,
  stage,
  readout,
  transport,
  tools,
}: {
  mode: PlayerMode
  header?: ReactNode
  /** The waveforms, and whatever sits over them. */
  stage: ReactNode
  /** The times under the stage. */
  readout?: ReactNode
  transport: ReactNode
  tools?: ReactNode
}) {
  const isPhone = useFrame() === 'phone'
  const isEditMode = mode === 'trim' || mode === 'split'
  const above = (
    <>
      {stage}
      {readout}
    </>
  )
  const body = (
    <>
      {isEditMode ? (
        above
      ) : (
        <div data-player-stage className="flex flex-1 flex-col gap-3">
          {above}
        </div>
      )}
      {/* Off the phone, one centered block with room between the transport and the tools. The
          wrapper stays on the phone too, so a frame change keeps the tools and an open panel
          mounted. */}
      <div className={isPhone ? 'contents' : 'mx-auto flex w-full max-w-sm flex-col gap-8'}>
        {transport}
        {tools !== undefined && (
          <div data-player-tools className={isPhone ? 'pt-3' : ''}>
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
