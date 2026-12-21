import { ExternalLink, Gauge } from 'lucide-react'
import type { ReactNode } from 'react'
import { usePlayingRecordingsSettled } from '../../billing/usePlayingRecordings'
import type { LocalRecordingLink } from '../../db/types'
import { useFrame } from '../../platform/frame'
import { Button } from '../../ui/Button'
import { ActionButtonRow } from '../../ui/ActionButtonRow'
import { TransportMark } from '../../ui/rowGlyphs'
import { OPEN } from '../links/linkNames'
import { useLinkRow } from '../links/useLinkRow'
import { usePlaybackEngine, useEngineState } from '../player/PlaybackEngineProvider'
import { TUNE_ROW_ORIGIN } from '../player/playLog'
import { PAUSE, PLAY, STOP } from '../player/transportCopy'
import { useRecordingHeldBack } from '../player/useRecordingHeldBack'
import { useStartTune } from '../player/usePlaybackQueue'
import { isPlaying, usePlayer } from '../player/usePlayer'
import { useTuneSource } from '../player/useTuneSource'
import { useOpenRecordingPage } from '../player/recordingPageOpener'
import type { RecordingView } from '../recordings/useRecordings'
import { PRACTICE } from './tuneActionsCopy'
import { tuneActions, type TuneAction, type TuneMainSource } from './tuneActions'
import type { TuneMediaData } from './useTuneMedia'

/** What a press on the main button does, or null when there is nothing to press. */
type MainPress = (() => void) | null

/** The main button, named for what a press does. One glyph morphs between play, pause, and stop. */
function MainButton({
  action,
  onPress,
}: {
  action: Exclude<TuneAction, 'practice'>
  onPress: () => void
}) {
  const label = { play: PLAY, pause: PAUSE, stop: STOP, open: OPEN }[action]
  return action === 'open' ? (
    <Button variant="primary" icon={ExternalLink} label={label} size="hero" onPress={onPress} />
  ) : (
    <Button
      variant="primary"
      glyph={<TransportMark shape={action} className="size-(--size-hero-glyph)" />}
      label={label}
      size="hero"
      onPress={onPress}
    />
  )
}

type RowProps = Omit<Parameters<typeof ActionButtons>[0], 'main' | 'onMain'> & { tuneId: string }

/**
 * A recording not on this device plays too, rather than offering Download: the player fetches
 * it, since a Download at the top of the page reads as downloading the tune. `useTuneSource`
 * offers only a recording that can play now. Loaded, the button pauses and resumes it in place.
 */
function RecordingActionButtons({ view, tuneId, ...rest }: { view: RecordingView } & RowProps) {
  const player = usePlayer()
  const engine = usePlaybackEngine()
  const engineSounds = useEngineState(engine, (state) => state.playing)
  const startTune = useStartTune(tuneId)
  const item = { kind: 'recording' as const, id: view.recording.id }
  const loaded = isPlaying(player, item)
  const playing = loaded && engineSounds
  const onMain = () => {
    if (playing) engine.pause()
    else if (loaded) engine.play()
    else if (startTune) startTune(item)
    else player.play(item, { origin: TUNE_ROW_ORIGIN })
  }
  return <ActionButtons {...rest} main={{ kind: 'recording', loaded, playing }} onMain={onMain} />
}

function LinkActionButtons({ link, tuneId, ...rest }: { link: LocalRecordingLink } & RowProps) {
  const { control, open, loaded } = useLinkRow(link)
  const item = { kind: 'link' as const, id: link.id }
  const startTune = useStartTune(tuneId)
  // Play starts the queue at the source `useTuneSource` picked, and plays a stopped link again
  // in place. A link that only opens on its own site is not in the queue, so it keeps opening
  // there.
  const onMain =
    open && (control === 'play' && !loaded && startTune ? () => startTune(item) : open.onOpen)
  return (
    <ActionButtons
      {...rest}
      main={onMain ? { kind: 'link', control } : null}
      onMain={onMain ?? null}
    />
  )
}

/** The row itself: each button shows only while it can act, and with none there is no row. */
function ActionButtons({
  main,
  onMain,
  practiceId,
  onPractice,
}: {
  main: TuneMainSource | null
  onMain: MainPress
  practiceId: string | null
  onPractice: (recordingId: string) => void
}) {
  const phone = useFrame() === 'phone'
  const actions = tuneActions({ main, practiceable: practiceId !== null })
  if (actions.length === 0) return null
  const buttons: ReactNode[] = actions.map((action) =>
    action === 'practice' ? (
      <Button
        key="practice"
        variant="secondary"
        icon={Gauge}
        label={PRACTICE}
        size="hero"
        onPress={() => {
          if (practiceId) onPractice(practiceId)
        }}
      />
    ) : (
      // One key for every main action, so the glyph morphs rather than remounts.
      <MainButton key="main" action={action} onPress={() => onMain?.()} />
    ),
  )
  return <ActionButtonRow tight={phone}>{buttons}</ActionButtonRow>
}

/**
 * What a musician does with the tune, under its title: play what it plays, or practice it. A
 * button shows only when it can act, and a tune with none has no row; its Recordings start card
 * is the way on.
 */
export function TuneActionButtons({ tuneId, media }: { tuneId: string; media: TuneMediaData }) {
  const player = usePlayer()
  const source = useTuneSource(tuneId, player.item?.kind === 'recording' ? player.item.id : null)
  const openPage = useOpenRecordingPage()
  const heldBack = useRecordingHeldBack()
  // Every recording plays until the plan and the recordings are read; waiting keeps a free plan
  // from flashing a button it then drops.
  const settled = usePlayingRecordingsSettled()

  // Held at the row's height until the source and the plan are read, so nothing shifts when they
  // arrive.
  if (source === undefined || !settled) return <div className="min-h-(--size-hero)" aria-hidden />

  // Practice takes only a recording the plan plays and this device holds, as Play does.
  const practiceable = (view: RecordingView) =>
    !heldBack(view.recording.id) && Boolean(view.file?.blob)
  const practiceId =
    source?.kind === 'recording' && practiceable(source.view)
      ? source.view.recording.id
      : (media.recordingRows.find((row) => practiceable(row.view))?.view.recording.id ?? null)

  const onPractice = (recordingId: string) =>
    openPage?.(recordingId, { tab: 'practice', source: 'tune', tuneId })
  const row = { practiceId, onPractice }
  if (source === null) return <ActionButtons {...row} main={null} onMain={null} />
  return source.kind === 'recording' ? (
    <RecordingActionButtons
      key={source.view.recording.id}
      view={source.view}
      tuneId={tuneId}
      {...row}
    />
  ) : (
    <LinkActionButtons key={source.link.id} link={source.link} tuneId={tuneId} {...row} />
  )
}
