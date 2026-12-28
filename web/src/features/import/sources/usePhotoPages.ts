import { useEffect, useLayoutEffect, useRef, useState } from 'react'
import { useLatest } from '../../../ui/useLatest'
import { makeThumbnail } from '../../scans/thumbnail'
import { pageImage } from './pageImage'

/** The most photo pages that one import takes. */
export const MOST_PAGES = 20

/** The height of the small copy that the grid of pages shows, sharp on a dense screen. */
const PREVIEW_PIXELS = 480

/** A photo that is ready to be sent and shown. Only the memory of this page holds it. */
export interface PageImage {
  blob: Blob
  width: number
  height: number
  url: string
  /** A small copy, so a grid of many pages never decodes them all at full size. */
  previewUrl: string
}

export interface PhotoPage {
  id: number
  /** Null while the photo is being prepared. */
  image: PageImage | null
}

export interface PhotoPages {
  /** The pages in the order they were added. A new list each time one changes. */
  pages: readonly PhotoPage[]
  /** True once every page can be sent. */
  isReady: boolean
  add: (files: readonly File[]) => void
  remove: (id: number) => void
  clear: () => void
}

/**
 * Hold the photos of an import in memory, made ready one at a time, as a large photo takes
 * hundreds of megabytes while it is open. Their addresses are released once no page shows them.
 *
 * @param onUnreadable - Called with the names of the photos that the browser could not open,
 *   which are left out.
 */
export function usePhotoPages(onUnreadable: (names: string[]) => void): PhotoPages {
  const [pages, setPages] = useState<readonly PhotoPage[]>([])
  const onUnreadableRef = useLatest(onUnreadable)
  const lastId = useRef(0)
  /** The pages that were removed, so a photo that still waits is not made ready for nothing. */
  const goneIds = useRef(new Set<number>())
  const lastIds = useRef<ReadonlySet<number>>(new Set())
  /** The photos added last, so the next ones wait for them. */
  const preparing = useRef(Promise.resolve())
  const urls = useRef(new Set<string>())
  const isMounted = useRef(false)

  const createUrl = (blob: Blob) => {
    const url = URL.createObjectURL(blob)
    urls.current.add(url)
    return url
  }
  // With the commit, as a later effect could release an address that the next commit shows.
  useLayoutEffect(() => {
    const ids = new Set(pages.map(({ id }) => id))
    for (const id of lastIds.current) if (!ids.has(id)) goneIds.current.add(id)
    lastIds.current = ids
    const shown = new Set(
      pages.flatMap(({ image }) => (image ? [image.url, image.previewUrl] : [])),
    )
    for (const url of urls.current) {
      if (shown.has(url)) continue
      URL.revokeObjectURL(url)
      urls.current.delete(url)
    }
  }, [pages])
  useEffect(() => {
    const created = urls.current
    isMounted.current = true
    return () => {
      isMounted.current = false
      for (const url of created) URL.revokeObjectURL(url)
      created.clear()
    }
  }, [])

  const prepare = async (added: readonly { id: number; file: File }[]) => {
    const isGone = (id: number) => !isMounted.current || goneIds.current.has(id)
    const unreadable: { id: number; name: string }[] = []
    for (const { id, file } of added) {
      if (isGone(id)) continue
      try {
        const { blob, width, height } = await pageImage(file)
        const preview = await makeThumbnail(blob, height, PREVIEW_PIXELS)
        // Nothing would release an address that is made now.
        if (isGone(id)) continue
        const image = { blob, width, height, url: createUrl(blob), previewUrl: createUrl(preview) }
        // Always a new list, so the addresses are released when the page has just gone.
        setPages((current) => current.map((page) => (page.id === id ? { ...page, image } : page)))
      } catch {
        // Every failure, such as a kind the browser cannot open or too little memory, loses this
        // photo and is shown to the person. The error can hold the file's name, so it is not
        // passed on, where a report could take it.
        unreadable.push({ id, name: file.name })
      }
    }
    // They keep their pages until here, so a page that is gone by now was cleared by the person.
    const lost = unreadable.filter(({ id }) => !isGone(id))
    if (lost.length === 0) return
    const lostIds = new Set(lost.map(({ id }) => id))
    setPages((current) => current.filter(({ id }) => !lostIds.has(id)))
    onUnreadableRef.current(lost.map(({ name }) => name))
  }

  return {
    pages,
    isReady: pages.length > 0 && pages.every(({ image }) => image !== null),
    add: (files) => {
      const added = files.map((file) => ({ id: (lastId.current += 1), file }))
      setPages((current) => [...current, ...added.map(({ id }) => ({ id, image: null }))])
      preparing.current = preparing.current.then(() => prepare(added))
    },
    remove: (removed) => setPages((current) => current.filter(({ id }) => id !== removed)),
    clear: () => setPages([]),
  }
}
