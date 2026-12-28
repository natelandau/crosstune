import { useLayoutEffect, useRef } from 'react'
import { useFrame } from '../../../platform/frame'
import { Button } from '../../../ui/Button'
import { Group } from '../../../ui/form/Group'
import { TextField } from '../../../ui/form/TextField'
import { restoreFocusIfLost } from '../../../ui/paneFocus'
import { TRY_AGAIN } from '../../recordings/export/exportCopy'
import {
  continueWithTunesLabel,
  COPY_PLAYLIST_LINK,
  HELP_WITH_PLAYLISTS,
  PLAYLIST_LINK,
  PLAYLIST_LINK_DETAIL_LARGE,
  PLAYLIST_LINK_PLACEHOLDER,
  PLAYLIST_PARTLY_READ,
  PLAYLIST_SERVICE_STEPS,
  PLAYLIST_STEPS,
  PLAYLIST_TIP,
  PLAYLISTS_HELP_URL,
  READING_PLAYLIST,
  SHARE_PLAYLIST_FIRST,
  SPOTIFY_COMING_SOON,
  WHERE_TO_FIND_LINK,
} from '../importCopy'
import { ImportHelp } from '../ImportHelp'
import { ImportNote } from '../ImportNote'
import type { PlaylistSession } from '../useImport'
import { ReadingSpinner } from './ReadingPage'
import { SourceLayout } from './SourceLayout'

const HELP = { label: HELP_WITH_PLAYLISTS, href: PLAYLISTS_HELP_URL }

const COPY_LINK_STEP = (
  <>
    {COPY_PLAYLIST_LINK}
    {SHARE_PLAYLIST_FIRST.map(({ service, step }) => (
      <span key={service}>
        {' '}
        <b className="font-semibold">{service}:</b> {step}
      </span>
    ))}
  </>
)

/** Takes the link of the playlist to import. */
export function PlaylistPage({ playlist }: { playlist: PlaylistSession }) {
  const { link, setLink, isSpotify, read } = playlist
  const isPhone = useFrame() === 'phone'
  const field = (
    <>
      {/* A form, so Return reads the playlist. */}
      <form
        onSubmit={(event) => {
          event.preventDefault()
          read()
        }}
      >
        <Group header={isPhone ? undefined : PLAYLIST_LINK}>
          <TextField
            standalone
            inputMode="url"
            enterKeyHint="go"
            label={PLAYLIST_LINK}
            placeholder={isPhone ? PLAYLIST_LINK : PLAYLIST_LINK_PLACEHOLDER}
            value={link}
            onChange={setLink}
            // The keyboard of a phone would cover where to find the link.
            autoFocus={!isPhone}
          />
        </Group>
      </form>
      <ImportNote text={isSpotify ? SPOTIFY_COMING_SOON : null} />
    </>
  )
  if (isPhone) {
    return (
      <>
        {field}
        <h3 className="t-body px-4 pt-6 font-semibold">{WHERE_TO_FIND_LINK}</h3>
        <ul className="t-body flex flex-col gap-2 px-4 pt-2">
          {PLAYLIST_SERVICE_STEPS.map(({ service, step }) => (
            <li key={service}>
              <b className="font-semibold">{service}:</b> {step}
            </li>
          ))}
        </ul>
        <ImportHelp {...HELP} />
      </>
    )
  }
  return (
    <SourceLayout
      intro={PLAYLIST_LINK_DETAIL_LARGE}
      steps={[COPY_LINK_STEP, ...PLAYLIST_STEPS]}
      tip={PLAYLIST_TIP}
      help={HELP}
    >
      {field}
    </SourceLayout>
  )
}

/** Shows how far a playlist is read. A read that stopped offers the rest of it, or the part. */
export function ReadingPlaylistPage({ playlist }: { playlist: PlaylistSession }) {
  const { count, part, readOn, takePart } = playlist
  const content = useRef<HTMLDivElement>(null)
  // Try Again leaves the page as it is pressed, with the focus on it.
  useLayoutEffect(() => {
    restoreFocusIfLost(() =>
      content.current?.closest<HTMLElement>('[data-pane-focus]')?.focus({ preventScroll: true }),
    )
  }, [part])
  return (
    <div ref={content}>
      {!part && <ReadingSpinner text={READING_PLAYLIST} count={count} />}
      <ImportNote text={part && PLAYLIST_PARTLY_READ}>
        {part && (
          <div className="flex flex-wrap gap-2">
            <Button variant="secondary" label={TRY_AGAIN} onPress={readOn} />
            <Button
              variant="secondary"
              label={continueWithTunesLabel(part.tunes.length)}
              onPress={takePart}
            />
          </div>
        )}
      </ImportNote>
    </div>
  )
}
