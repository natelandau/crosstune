import { formatDuration } from '../../../text/format'
import { Waveform } from '../../../ui/player/Waveform'
import { PLAYERS_LABEL } from '../../recordings/recordingsCopy'
import { NEW_SAMPLE_RECORDING } from '../sampleRecording'
import { LinkedTuneRow } from './LinkedTuneRow'
import { SamplePlayerChip } from './SamplePlayerChip'
import { SampleRise } from './SampleRise'
import { Ring, TransportMark } from '../../../ui/rowGlyphs'
import { SavedRecordingMap } from './SavedRecordingMap'
import { SAMPLE_LOUDEST, samplePeaks } from './samplePeaks'
import { CARD_PANEL, CONTROL_PANEL } from './tuneCardLayout'

const SAVED_PEAKS = samplePeaks(NEW_SAMPLE_RECORDING.levels, NEW_SAMPLE_RECORDING.lengthMs)

/** The saved recording's row: a play mark in a ring, its title and length, and its waveform. */
function RecordingRow() {
  return (
    <div className={`${CONTROL_PANEL} flex items-center gap-2.5`}>
      <Ring className="text-primary">
        <TransportMark shape="play" className="size-2.5" />
      </Ring>
      <span className="flex min-w-0 flex-1 flex-col gap-1">
        <span className="flex items-baseline gap-2">
          <span className="t-secondary text-primary min-w-0 flex-1 truncate font-semibold">
            {NEW_SAMPLE_RECORDING.title}
          </span>
          <span className="t-secondary text-secondary t-num">
            {formatDuration(NEW_SAMPLE_RECORDING.lengthMs)}
          </span>
        </span>
        {/* Nothing played yet, so every bar takes the unplayed color. */}
        <Waveform
          size="strip"
          peaks={SAVED_PEAKS}
          loudest={SAMPLE_LOUDEST}
          lengthMs={NEW_SAMPLE_RECORDING.lengthMs}
          positionMs={0}
          heightClass="h-[18px]"
          decorative
        />
      </span>
    </div>
  )
}

/**
 * The saved recording, top to bottom: its row, the map of where it was played, and its players
 * and linked tune. Each piece rises in turn once `isSaved`.
 */
export function SavedRecording({
  isSaved,
  isTuneLinked,
}: {
  isSaved: boolean
  isTuneLinked: boolean
}) {
  return (
    <div className="flex flex-col gap-2.5">
      <SampleRise isShown={isSaved}>
        <RecordingRow />
      </SampleRise>
      <SavedRecordingMap isSaved={isSaved} />
      <SampleRise order={3} isShown={isSaved} className={CARD_PANEL}>
        <div className="flex items-center gap-2.5 p-3">
          <span className="t-caption text-secondary">{PLAYERS_LABEL}</span>
          <span className="flex min-w-0 flex-1 gap-1.5">
            {NEW_SAMPLE_RECORDING.players.map((player) => (
              <SamplePlayerChip key={player.name} player={player} />
            ))}
          </span>
        </div>
        <div className="bg-border h-px" />
        <SampleRise order={4} isShown={isSaved}>
          <LinkedTuneRow isLinked={isTuneLinked} />
        </SampleRise>
      </SampleRise>
    </div>
  )
}
