import { ExternalLink, Gauge, Play, Square, SquarePen, TextQuote } from 'lucide-react'
import type { ReactNode } from 'react'
import { usePlayingRecordingsSettled } from '../../billing/usePlayingRecordings'
import type { LocalRecordingLink } from '../../db/types'
import { useFrame } from '../../platform/frame'
import { Button } from '../../ui/Button'
import { ActionButtonRow } from '../../ui/ActionButtonRow'
import { EDIT } from '../../ui/confirmCopy'
import { OPEN } from '../links/linkNames'
import type { LinkControl } from '../links/linkControl'
import { useLinkRow } from '../links/useLinkRow'
import { TUNE_ROW_ORIGIN } from '../player/playLog'
import { PLAY, STOP } from '../player/transportCopy'
import { useRecordingHeldBack } from '../player/useRecordingHeldBack'
import { useStartTune } from '../player/usePlaybackQueue'
import { isSounding, usePlayer } from '../player/usePlayer'
import { useTuneSource } from '../player/useTuneSource'
import { useOpenRecordingPage } from '../player/recordingPageOpener'
import type { RecordingView } from '../recordings/useRecordings'
import { LYRICS_SECTION } from './tuneScreenCopy'
import { PRACTICE } from './tuneActionsCopy'
import type { TuneMediaData } from './useTuneMedia'

/** What the main button does now. */
interface PlayAction {
  control: LinkControl
  onPress: () => void
}

/** The main button, named for what a press does: play, stop, or open a link on its own site. */
function PlayButton({ control, onPress }: PlayAction) {
  const [label, icon] =
    control === 'close' ? [STOP, Square] : control === 'open' ? [OPEN, ExternalLink] : [PLAY, Play]
  return (
    <Button variant="primary" icon={icon} solidIcon label={label} fullWidth onPress={onPress} />
  )
}

type RowProps = Omit<Parameters<typeof ActionButtons>[0], 'play'> & { tuneId: string }

/**
 * A recording not on this device plays too, rather than offering Download: the player fetches
 * it, since a Download at the top of the page reads as downloading the tune. `useTuneSource`
 * offers only a recording that can play now.
 */
function RecordingActionButtons({ view, tuneId, ...rest }: { view: RecordingView } & RowProps) {
  const player = usePlayer()
  const startTune = useStartTune(tuneId)
  const item = { kind: 'recording' as const, id: view.recording.id }
  const play: PlayAction = isSounding(player, item)
    ? { control: 'close', onPress: () => player.close() }
    : {
        control: 'play',
        onPress: () =>
          startTune ? startTune(item) : player.play(item, { origin: TUNE_ROW_ORIGIN }),
      }
  return <ActionButtons {...rest} play={play} />
}

function LinkActionButtons({ link, tuneId, ...rest }: { link: LocalRecordingLink } & RowProps) {
  const { control, open, loaded } = useLinkRow(link)
  const item = { kind: 'link' as const, id: link.id }
  const startTune = useStartTune(tuneId)
  // Play starts the queue at the source `useTuneSource` picked, and plays a stopped link again
  // in place. A link that only opens on its own site is not in the queue, so it keeps opening
  // there.
  const onPress =
    open && (control === 'play' && !loaded && startTune ? () => startTune(item) : open.onOpen)
  return <ActionButtons {...rest} play={onPress ? { control, onPress } : null} />
}

/** The row itself: each button shows only while it can act, and with none there is no row. */
function ActionButtons({
  play,
  practiceId,
  onPractice,
  onLyrics,
  onEdit,
}: {
  play: PlayAction | null
  practiceId: string | null
  onPractice: (recordingId: string) => void
  /** Opens the lyrics reader, or null when the tune has no lyrics. */
  onLyrics: (() => void) | null
  /** Opens the whole tune form, or null to leave Edit out. */
  onEdit: (() => void) | null
}) {
  const phone = useFrame() === 'phone'
  if (!play && !practiceId && !onLyrics && !onEdit) return null
  const buttons: ReactNode[] = []
  if (play) buttons.push(<PlayButton key="play" {...play} />)
  if (practiceId) {
    buttons.push(
      <Button
        key="practice"
        variant="secondary"
        icon={Gauge}
        label={PRACTICE}
        fullWidth
        onPress={() => onPractice(practiceId)}
      />,
    )
  }
  if (onLyrics) {
    buttons.push(
      <Button
        key="lyrics"
        variant="secondary"
        icon={TextQuote}
        label={LYRICS_SECTION}
        fullWidth
        onPress={onLyrics}
      />,
    )
  }
  if (onEdit) {
    buttons.push(
      <Button
        key="edit"
        variant="secondary"
        icon={SquarePen}
        label={EDIT}
        fullWidth
        onPress={onEdit}
      />,
    )
  }
  return <ActionButtonRow tight={phone}>{buttons}</ActionButtonRow>
}

/**
 * What a musician does with the tune, under its title: play what it plays, practice it, read
 * its lyrics, or edit it. A button shows only when it can act, and a tune with none has no row;
 * its Recordings start card is the way on.
 */
export function TuneActionButtons({
  tuneId,
  media,
  onLyrics,
  onEdit,
}: {
  tuneId: string
  media: TuneMediaData
  /** Opens the lyrics reader, or null when the tune has no lyrics. */
  onLyrics: (() => void) | null
  /** Opens the whole tune form, or null to leave Edit out. */
  onEdit: (() => void) | null
}) {
  const player = usePlayer()
  const source = useTuneSource(tuneId, player.item?.kind === 'recording' ? player.item.id : null)
  const openPage = useOpenRecordingPage()
  const heldBack = useRecordingHeldBack()
  // Every recording plays until the plan and the recordings are read; waiting keeps a free plan
  // from flashing a button it then drops.
  const settled = usePlayingRecordingsSettled()

  // Held at the row's height until the source and the plan are read, so nothing shifts when they
  // arrive.
  if (source === undefined || !settled)
    return <div className="min-h-(--size-regular)" aria-hidden />

  // Practice takes only a recording the plan plays and this device holds, as Play does.
  const practiceable = (view: RecordingView) =>
    !heldBack(view.recording.id) && Boolean(view.file?.blob)
  const practiceId =
    source?.kind === 'recording' && practiceable(source.view)
      ? source.view.recording.id
      : (media.recordingRows.find((row) => practiceable(row.view))?.view.recording.id ?? null)

  const onPractice = (recordingId: string) =>
    openPage?.(recordingId, { tab: 'practice', source: 'tune', tuneId })
  const row = { practiceId, onPractice, onLyrics, onEdit }
  if (source === null) return <ActionButtons {...row} play={null} />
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
