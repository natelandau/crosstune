import { page } from 'vitest/browser'
import { PlayingRecordingsProvider } from '../billing/PlayingRecordingsProvider'
import { usePlayingRecordings } from '../billing/usePlayingRecordings'

/**
 * Shows how many more recordings the plan holds, for a test that must not tap before the app has
 * read it. Mount it beside the app in `wrap`: its provider shares the app's reads.
 */
export function RoomProbe() {
  return (
    <PlayingRecordingsProvider>
      <Room />
    </PlayingRecordingsProvider>
  )
}

function Room() {
  return <p data-testid="room">{String(usePlayingRecordings().room)}</p>
}

// eslint-disable-next-line react-refresh/only-export-components
export const roomProbe = () => page.getByTestId('room')
