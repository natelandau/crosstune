import { AArrowDown, AArrowUp, Pencil, Share, X } from 'lucide-react'
import { AnimatePresence } from 'motion/react'
import { useState } from 'react'
import { LARGER_TEXT, lyricsTitle, SMALLER_TEXT } from './lyricsCopy'
import { useLyricsReader, type LyricsReader as Reader } from './useLyricsReader'
import { SHARE } from '../recordings/export/exportCopy'
import { EDIT_LYRICS } from '../tune/tuneScreenCopy'
import { CLOSE } from '../../ui/confirmCopy'
import { FullScreenCover } from '../../ui/FullScreenCover'
import { ErrorLine } from '../../ui/ErrorLine'
import { IconButton } from '../../ui/IconButton'
import { LyricsEditor } from './LyricsEditor'
import { Verses } from './Verses'

/**
 * A tune's words at reading distance, over the whole window on the app's page background. It
 * carries no control but the size, Share, the editor, and the way out. Escape closes it and focus
 * returns to the control that opened it. The page passes the tune it already reads, and closes the
 * reader by `isOpen` once that tune is gone.
 */
export function LyricsReader({
  tuneId,
  title,
  lyrics,
  isOpen,
  onOpenChange,
  zoomName,
}: {
  tuneId: string
  title: string
  lyrics: string | null
  isOpen: boolean
  onOpenChange: (open: boolean) => void
  /** The `ZoomOrigin` the reader zooms out of and back into. */
  zoomName?: string
}) {
  // The words and name last shown, kept through the fade out, since a tune that has gone
  // closes the reader with an empty title and no words.
  const [shown, setShown] = useState({ title, lyrics })
  if (isOpen && (shown.title !== title || shown.lyrics !== lyrics)) setShown({ title, lyrics })
  const reader = useLyricsReader({
    open: isOpen,
    tuneId,
    title: shown.title,
    lyrics: shown.lyrics,
  })
  return (
    <AnimatePresence>
      {isOpen && (
        <ReaderSurface
          title={shown.title}
          lyrics={shown.lyrics}
          reader={reader}
          zoomName={zoomName}
          onClose={() => onOpenChange(false)}
        />
      )}
    </AnimatePresence>
  )
}

function ReaderSurface({
  title,
  lyrics,
  reader,
  zoomName,
  onClose,
}: {
  title: string
  lyrics: string | null
  reader: Reader
  zoomName?: string
  onClose: () => void
}) {
  return (
    <FullScreenCover label={lyricsTitle(title)} onClose={onClose} zoomName={zoomName}>
      <header className="flex items-center gap-1 px-2 pt-[max(0.5rem,env(safe-area-inset-top))] pb-2">
        <h2 className="t-heading min-w-0 flex-1 px-2 break-words">{title}</h2>
        <IconButton
          icon={AArrowDown}
          label={SMALLER_TEXT}
          // aria-disabled rather than disabled: a disabled control cannot hold focus, so a
          // keyboard reaching the end of the scale would be dropped to the document.
          aria-disabled={reader.atSmallest}
          onPress={reader.smaller}
        />
        <IconButton
          icon={AArrowUp}
          label={LARGER_TEXT}
          aria-disabled={reader.atLargest}
          onPress={reader.larger}
        />
        {reader.share && <IconButton icon={Share} label={SHARE} onPress={reader.share} />}
        <IconButton icon={Pencil} label={EDIT_LYRICS} onPress={() => reader.setEditing(true)} />
        <IconButton icon={X} label={CLOSE} onPress={onClose} />
      </header>
      <ErrorLine error={reader.shareError} place="bar" />
      <div className="min-h-0 flex-1 overflow-y-auto">
        {/* The tail lets the last verse scroll to the middle of the screen, which is where
            a propped phone is read, rather than sitting against the bottom edge. */}
        <div className="px-4 pt-4 pb-[45vh]">
          {/* The measure is in the words' own size, so it widens with each step. */}
          <Verses verses={reader.verses} step={reader.step} className="mx-auto max-w-[38ch]" />
        </div>
      </div>
      <p role="status" className="sr-only">
        {reader.announced}
      </p>
      <LyricsEditor
        isOpen={reader.editing}
        onOpenChange={reader.setEditing}
        value={lyrics ?? ''}
        onSave={reader.save}
        error={reader.error}
        pending={reader.pending}
      />
    </FullScreenCover>
  )
}
