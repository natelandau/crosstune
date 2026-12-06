import { CapsuleLabel } from '../../../ui/Capsule'
import type { SamplePlayer } from '../sampleRecording'

/**
 * A player on the recording: their initials in a tinted disc, as the account button draws them,
 * beside their name as a token chip.
 */
export function SamplePlayerChip({ player }: { player: SamplePlayer }) {
  return (
    <span className="flex items-center gap-1">
      <span className="bg-tint text-on-tint t-tab grid size-6 shrink-0 place-items-center rounded-full font-bold">
        {player.initials}
      </span>
      <CapsuleLabel className="shrink-0 whitespace-nowrap">{player.name}</CapsuleLabel>
    </span>
  )
}
