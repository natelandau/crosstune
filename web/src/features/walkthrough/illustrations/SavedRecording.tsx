import { useRef } from 'react'
import { formatDuration } from '../../../text/format'
import { useElementSize } from '../../../ui/useElementSize'
import { GAIN } from '../../capture/waveformBars'
import { PLAYERS_LABEL } from '../../recordings/recordingsCopy'
import { NEW_SAMPLE_RECORDING } from '../sampleRecording'
import { LinkedTuneRow } from './LinkedTuneRow'
import { SamplePlayerChip } from './SamplePlayerChip'
import { SampleRise } from './SampleRise'
import { SampleTransportDisc } from './SampleTransportDisc'
import { SavedRecordingMap } from './SavedRecordingMap'
import { spreadBars } from './spreadBars'
import { CARD_PANEL, CONTROL_PANEL } from './tuneCardLayout'

const SAVED_WAVEFORM = { height: 18, maxBarWidth: 2 }

/** The saved row's small waveform: every level once, spread across the row in the unplayed color. */
function SampleSavedWaveform() {
  const ref = useRef<HTMLDivElement>(null)
  const { width } = useElementSize(ref)
  const { height, maxBarWidth } = SAVED_WAVEFORM
  const { barWidth, bars } = spreadBars({
    levels: NEW_SAMPLE_RECORDING.levels,
    width,
    height,
    maxBarWidth,
    gain: GAIN,
  })
  return (
    <div ref={ref} className="h-[18px] w-full">
      <svg width={width} height={height} className="fill-text-tertiary block">
        {bars.map((bar, index) => (
          <rect
            key={index}
            x={bar.x}
            y={bar.y}
            width={barWidth}
            height={bar.height}
            rx={barWidth / 2}
          />
        ))}
      </svg>
    </div>
  )
}

/** The saved recording's row: a play disc, its title and length, and its waveform. */
function RecordingRow() {
  return (
    <div className={`${CONTROL_PANEL} flex items-center gap-2.5`}>
      <SampleTransportDisc shape="play" />
      <span className="flex min-w-0 flex-1 flex-col gap-1">
        <span className="flex items-baseline gap-2">
          <span className="t-secondary text-primary min-w-0 flex-1 truncate font-semibold">
            {NEW_SAMPLE_RECORDING.title}
          </span>
          <span className="t-secondary text-secondary t-num">
            {formatDuration(NEW_SAMPLE_RECORDING.lengthMs)}
          </span>
        </span>
        <SampleSavedWaveform />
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
