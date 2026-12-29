import { useLayoutEffect, useRef } from 'react'
import { useOnline } from '../../../sync/SyncProvider'
import { countTunes } from '../../../text/format'
import { Button } from '../../../ui/Button'
import { Group } from '../../../ui/form/Group'
import { restoreFocusIfLost } from '../../../ui/paneFocus'
import { TRY_AGAIN } from '../../recordings/export/exportCopy'
import {
  NO_TUNES_ON_PAGE,
  PAGE_FAILED,
  PAGE_NO_CONNECTION,
  photoPageName,
  readingPageText,
  retryPageName,
} from '../importCopy'
import type { PhotoSession } from '../useImport'
import { PhotosBlockNote } from './PhotosBlockNote'
import { ReadingBar } from './ReadingPage'
import type { PhotoPage } from './usePhotoPages'

// The last free read can leave none for later, which is no news while the pages are all read.
const NOT_STOPPED = { block: null, allowance: null }

/** A photo page that gave no tunes. */
interface PageTrouble {
  page: PhotoPage
  index: number
  /** Null for a page that was never sent. */
  text: string | null
  canRetry: boolean
}

/** Shows how far the photos are, the tunes found so far, and the pages that gave none. */
export function ReadingPhotosPage({
  photos,
  onGetPremium,
}: {
  photos: PhotoSession
  onGetPremium: () => void
}) {
  const { pages, results, placeRead: place, canRetry, retry } = photos
  const online = useOnline()
  const content = useRef<HTMLDivElement>(null)
  // Try Again leaves the page as it is pressed, with the focus on it.
  useLayoutEffect(() => {
    restoreFocusIfLost(() =>
      content.current?.closest<HTMLElement>('[data-pane-focus]')?.focus({ preventScroll: true }),
    )
  }, [results])

  const isStopped = place === null && pages.some(({ id }) => results.get(id)?.kind !== 'ok')
  const image = place === null ? null : pages[place]?.image
  const text = place === null ? null : readingPageText(place + 1, pages.length)
  const tunes = pages.flatMap(({ id }) => {
    const result = results.get(id)
    return result?.kind === 'ok' ? result.tunes : []
  })
  const troubles = pages.flatMap((page, index): PageTrouble[] => {
    const result = results.get(page.id)
    if (result?.kind === 'ok') {
      return result.tunes.length > 0
        ? []
        : [{ page, index, text: NO_TUNES_ON_PAGE, canRetry: false }]
    }
    if (result?.kind === 'failed' || result?.kind === 'offline' || result?.kind === 'unusable') {
      const hasNoResponse = result.kind === 'offline' || 'hasNoResponse' in result
      return [{ page, index, text: hasNoResponse ? PAGE_NO_CONNECTION : PAGE_FAILED, canRetry }]
    }
    // The bar speaks for the pages that still wait. A limit stopped any other, or it was not sent.
    return result || place === null ? [{ page, index, text: null, canRetry }] : []
  })
  return (
    <div ref={content} className="flex flex-col pt-4">
      {image && place !== null && (
        <img
          src={image.url}
          alt={photoPageName(place)}
          className="mx-auto max-h-64 max-w-full rounded-(--radius) object-contain px-4"
        />
      )}
      <div role="status" className="flex flex-col items-center px-4 pt-4 text-center">
        {text && <p className="t-body font-semibold">{text}</p>}
        <p className="t-secondary t-num text-secondary">{countTunes(tunes.length)}</p>
        {/* The rows that show these hold buttons, which a live region would read out too. */}
        {troubles.map(
          ({ page, index, text: trouble }) =>
            trouble && (
              <p key={page.id} className="sr-only">
                {`${photoPageName(index)}: ${trouble}`}
              </p>
            ),
        )}
      </div>
      {text && (
        <div className="px-4">
          {/* The results still hold those of the pages that were removed. */}
          <ReadingBar
            name={text}
            done={pages.filter(({ id }) => results.has(id)).length}
            total={pages.length}
          />
        </div>
      )}
      <PhotosBlockNote
        photos={isStopped ? photos : NOT_STOPPED}
        isOffline={!online}
        onGetPremium={onGetPremium}
      />
      {troubles.length > 0 && (
        <Group>
          {troubles.map(({ page, index, text: trouble, canRetry }) => (
            <div key={page.id} className="flex items-center gap-3 px-4 py-2.5">
              <div className="min-w-0 flex-1">
                <p className="t-body font-semibold">{photoPageName(index)}</p>
                {trouble && <p className="t-secondary text-secondary">{trouble}</p>}
              </div>
              {canRetry && (
                <Button
                  label={TRY_AGAIN}
                  name={retryPageName(TRY_AGAIN, photoPageName(index))}
                  onPress={() => retry(page)}
                />
              )}
            </div>
          ))}
        </Group>
      )}
      {tunes.length > 0 && (
        <Group>
          {tunes.map(({ title, key }, index) => (
            <div key={index} className="px-4 py-2">
              <p className="t-body wrap-anywhere">{title}</p>
              {key && <p className="t-secondary text-secondary">{key}</p>}
            </div>
          ))}
        </Group>
      )}
    </div>
  )
}
