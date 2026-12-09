import { PlayerLayout } from '../../ui/player/PlayerLayout'
import { Transport } from '../../ui/player/Transport'
import { usePlaybackEngine } from '../player/PlaybackEngineProvider'
import { PAUSE } from '../player/transportCopy'
import { PLAY_SELECTION, PREVIEW_END, SAVE_TRIM } from './trimViewCopy'
import { TRIM } from './trimCopy'
import { TrimReadout, TrimStrips } from './TrimSurface'
import { stripProps, useTrimEditor } from './useTrimEditor'
import { useConfirm } from '../../ui/Confirm'
import { ErrorLine } from '../../ui/ErrorLine'
import { CONTROLS_CAPPED, EditorHeader, type RecordingEditorProps } from './EditorHeader'
import { Button } from '../../ui/Button'

/**
 * Trim in place of practice. The recording page holds the engine at 100% speed and no pitch shift while it shows,
 * so what is heard is exactly what is cut. Escape steps back out to practice, as Cancel does,
 * except while a confirmed trim is being written, which then finishes and leaves on its own.
 */
export function TrimPanel({
  view,
  shown,
  isTop,
  stepOutRef,
  onDone,
  onTrimmedElsewhere,
}: RecordingEditorProps) {
  const engine = usePlaybackEngine()
  const confirm = useConfirm()
  const editor = useTrimEditor({
    view,
    engine,
    confirm,
    onDone,
    onTrimmedElsewhere,
    isTop,
  })
  const {
    trim,
    low,
    loaded,
    playing,
    changed,
    showInDetail,
    togglePlay,
    previewEnd,
    zoom,
    fit,
    canZoomIn,
    canZoomOut,
    save,
    saving,
    error,
  } = editor

  return (
    <PlayerLayout
      mode="trim"
      header={
        <EditorHeader
          title={TRIM}
          saveLabel={SAVE_TRIM}
          isTop={isTop}
          stepOutRef={stepOutRef}
          saving={saving}
          canSave={changed}
          onDone={onDone}
          onSave={(track) => void save(track)}
        />
      }
      stage={
        <div data-trim className="flex flex-col gap-5">
          <ErrorLine error={error} place="stack" />
          <TrimStrips
            {...stripProps(editor)}
            shown={shown}
            zoom={{
              canZoomOut,
              canZoomIn,
              canFit: loaded,
              onZoom: zoom,
              onFit: fit,
            }}
          />
        </div>
      }
      readout={
        <div className={`${CONTROLS_CAPPED} flex`}>
          <TrimReadout trim={trim} low={low} typeClass="t-secondary" />
        </div>
      }
      transport={
        <div className={`${CONTROLS_CAPPED} flex flex-col gap-5`}>
          <Transport
            playing={playing}
            playLabel={playing ? PAUSE : PLAY_SELECTION}
            disabled={!loaded}
            sides="trimEdges"
            onGoToStart={() => showInDetail('start')}
            onGoToEnd={() => showInDetail('end')}
            onTogglePlay={togglePlay}
          />
          <div className="flex justify-center">
            <Button label={PREVIEW_END} isDisabled={!loaded} onPress={previewEnd} />
          </div>
        </div>
      }
    />
  )
}
