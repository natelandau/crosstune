import { LoaderCircle, Plus, X } from 'lucide-react'
import { useLayoutEffect, useRef, type RefObject } from 'react'
import { useFrame } from '../../../platform/frame'
import { Button } from '../../../ui/Button'
import { IconButton } from '../../../ui/IconButton'
import { restoreFocusIfLost } from '../../../ui/paneFocus'
import {
  ADD_EVERY_PAGE,
  ADD_PAGE,
  CHOOSE_PHOTOS,
  CHOOSE_PHOTOS_BUTTON,
  DROP_PHOTOS,
  freeReadsText,
  GET_PREMIUM,
  HELP_WITH_PHOTOS,
  INCLUDE_EVERY_PAGE,
  PHOTO_STEPS,
  PHOTO_TIP,
  photoPageName,
  PHOTOS_HELP_URL,
  PHOTOS_INTRO,
  removePageName,
  TAKE_PHOTO,
} from '../importCopy'
import { ImportHelp } from '../ImportHelp'
import type { PhotoSession } from '../useImport'
import { PhotosBlockNote } from './PhotosBlockNote'
import { SourceLayout } from './SourceLayout'
import { freeReadsLeft } from './useAllowance'
import type { PhotoPage } from './usePhotoPages'

const HELP = { label: HELP_WITH_PHOTOS, href: PHOTOS_HELP_URL }

/** Takes photos of the pages of a list. Nothing is sent before Continue. */
export function PhotosPage({
  photos,
  onFiles,
  onGetPremium,
}: {
  photos: PhotoSession
  onFiles: (files: File[]) => void
  onGetPremium: () => void
}) {
  const { pages, allowance, block, uses, room } = photos
  const isPhone = useFrame() === 'phone'
  const camera = useRef<HTMLInputElement>(null)
  const library = useRef<HTMLInputElement>(null)
  const addButton = useRef<HTMLButtonElement>(null)
  // The buttons change with the first page, and the one that had the focus can go.
  useLayoutEffect(() => {
    restoreFocusIfLost(() => addButton.current?.focus({ preventScroll: true }))
  }, [pages.length])

  const freeReads = allowance && freeReadsLeft(allowance)
  const isFull = room === 0 || block !== null
  // The note over the pages says that none is left.
  const showsFreeReads = freeReads !== null && block === null
  // Until the number is known, a hidden line keeps its place, so nothing moves as it comes.
  const freeReadsNote = (showsFreeReads || !allowance) && (
    <span className={allowance ? undefined : 'invisible'}>
      {freeReadsText(freeReads ?? 0, uses)}
    </span>
  )
  const getPremium = showsFreeReads && isFull && (
    <Button variant="secondary" label={GET_PREMIUM} onPress={onGetPremium} />
  )
  const blockNote = <PhotosBlockNote photos={photos} onGetPremium={onGetPremium} />
  const pickers = (
    <>
      <PhotoInput ref={camera} capture="environment" onFiles={onFiles} />
      <PhotoInput ref={library} multiple onFiles={onFiles} />
    </>
  )

  if (isPhone) {
    return (
      <>
        {blockNote}
        <PageGrid photos={photos} />
        <div className="flex flex-col items-center gap-3 px-4 pt-6 text-center">
          {pages.length === 0 ? (
            <>
              <Button
                variant="secondary"
                label={TAKE_PHOTO}
                aria-disabled={isFull}
                onPress={() => camera.current?.click()}
              />
              <Button
                ref={addButton}
                variant="secondary"
                label={CHOOSE_PHOTOS}
                aria-disabled={isFull}
                onPress={() => library.current?.click()}
              />
            </>
          ) : (
            <Button
              ref={addButton}
              variant="secondary"
              icon={Plus}
              label={ADD_PAGE}
              // Off, but able to keep the focus as the last page is added.
              aria-disabled={isFull}
              onPress={() => library.current?.click()}
            />
          )}
          <div className="t-secondary text-secondary">
            <p>{INCLUDE_EVERY_PAGE}</p>
            {freeReadsNote && <p>{freeReadsNote}</p>}
          </div>
          {getPremium}
        </div>
        {pickers}
        <ImportHelp {...HELP} />
      </>
    )
  }
  return (
    <SourceLayout intro={PHOTOS_INTRO} steps={PHOTO_STEPS} tip={PHOTO_TIP} help={HELP}>
      {blockNote}
      <div className="border-strong mt-4 flex flex-col items-center gap-3 rounded-(--radius) border-[1.5px] border-dashed px-4 py-12 text-center">
        <p className="t-body font-semibold">{DROP_PHOTOS}</p>
        <p className="t-secondary text-secondary">
          {ADD_EVERY_PAGE} {freeReadsNote}
        </p>
        <Button
          variant="secondary"
          ref={addButton}
          label={CHOOSE_PHOTOS_BUTTON}
          aria-disabled={isFull}
          onPress={() => library.current?.click()}
        />
        {getPremium}
        {pickers}
      </div>
      <PageGrid photos={photos} />
    </SourceLayout>
  )
}

/** The pages in their order, each with its number and, while its read is not spent, its removal. */
function PageGrid({ photos }: { photos: PhotoSession }) {
  const { pages, canRemove, remove } = photos
  const removeButtons = useRef(new Map<number, HTMLButtonElement>())
  /** The page whose button takes the focus once the removed page is gone. */
  const focusNext = useRef<number | null>(null)
  useLayoutEffect(() => {
    if (focusNext.current === null) return
    removeButtons.current.get(focusNext.current)?.focus({ preventScroll: true })
    focusNext.current = null
  }, [pages])

  const removeAt = (index: number, page: PhotoPage) => {
    const next = pages.slice(index + 1).find(canRemove) ?? pages.slice(0, index).findLast(canRemove)
    focusNext.current = next?.id ?? null
    remove(page)
  }

  if (pages.length === 0) return null
  return (
    <ul className="grid grid-cols-[repeat(auto-fill,minmax(min(8.5rem,40%),1fr))] gap-4 px-4 pt-4">
      {pages.map((page, index) => (
        <li key={page.id} className="relative flex min-w-0 flex-col gap-1.5 text-center">
          <span className="bg-surface grid aspect-3/4 place-items-center overflow-hidden rounded-(--radius)">
            {page.image ? (
              <img
                src={page.image.previewUrl}
                alt={photoPageName(index)}
                decoding="async"
                className="size-full object-contain"
              />
            ) : (
              <LoaderCircle
                className="text-secondary size-6 animate-spin motion-reduce:animate-none"
                aria-hidden
              />
            )}
          </span>
          <span className="t-secondary text-secondary">{photoPageName(index)}</span>
          {canRemove(page) && (
            <span className="absolute end-1 top-1">
              <IconButton
                ref={(button) => {
                  if (button) removeButtons.current.set(page.id, button)
                  else removeButtons.current.delete(page.id)
                }}
                icon={X}
                variant="neutral"
                label={removePageName(index)}
                onPress={() => removeAt(index, page)}
              />
            </span>
          )}
        </li>
      ))}
    </ul>
  )
}

/**
 * The browser's own picker, which cannot be styled. It hides behind a button, out of the tab order
 * and the tree, and opens only from a press.
 */
function PhotoInput({
  ref,
  onFiles,
  ...picker
}: {
  ref: RefObject<HTMLInputElement | null>
  onFiles: (files: File[]) => void
  multiple?: boolean
  /** Opens the camera, where there is one. */
  capture?: 'environment'
}) {
  return (
    <input
      ref={ref}
      type="file"
      accept="image/*"
      hidden
      aria-hidden
      tabIndex={-1}
      {...picker}
      onChange={(event) => {
        const files = [...(event.target.files ?? [])]
        event.target.value = ''
        onFiles(files)
      }}
    />
  )
}
