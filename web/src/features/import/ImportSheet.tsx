import { ChevronLeft } from 'lucide-react'
import { useCallback, useId, useLayoutEffect, useRef, type ReactNode, type RefObject } from 'react'
import type { PagePosition } from '../../api/types'
import type { ImportEntry } from '../../usage/events'
import { BACK, CONTINUE, DONE } from '../../ui/confirmCopy'
import { moveFocusAfterDialog } from '../../ui/dialogFocus'
import { ErrorLine } from '../../ui/ErrorLine'
import { scrollerOf } from '../../ui/edgeScroll'
import { isFocusLost } from '../../ui/paneFocus'
import { Sheet, type SheetCancel, type SheetPrimary } from '../../ui/Sheet'
import { primaryDisabled } from '../../ui/sheetPrimary'
import { usePremiumSheet } from '../plan/PremiumSheetProvider'
import { EDIT_TUNE_TITLE } from '../tune/tuneFormCopy'
import { useFrame } from '../../platform/frame'
import { ColumnsPage } from './ColumnsPage'
import { ContinueWithGoogle, SheetsPage } from './google/SheetsPage'
import { ImportSourcePage } from './ImportSourcePage'
import {
  ALLOW_AND_CONTINUE,
  CHOOSE_A_TAB,
  COLUMNS,
  FILE,
  GOOGLE_SHEETS,
  IMPORT_ANOTHER_LIST,
  IMPORT_TUNES,
  LOOKING_UP_LINKS,
  NOT_NOW,
  NOT_READ_BY_AI,
  PASTE,
  PHOTOS,
  PLAYLIST_LINK,
  READING_LIST,
  READING_PLAYLIST,
  REVIEW,
  SET_FOR_ALL,
  importDoneTitle,
  readingPageText,
  writeTunesLabel,
} from './importCopy'
import { ImportNote } from './ImportNote'
import type { ImportPage } from './importPages'
import { OPENER, openerMark } from './openerMark'
import { LeftToChoose } from './LeftToChoose'
import { PermissionPage } from './PermissionPage'
import { DonePage } from './review/DonePage'
import { EditFoundTunePage } from './review/EditFoundTunePage'
import { LineCrop } from './review/PagePhoto'
import { PhotoCropContext } from './review/PhotoCropContext'
import { ReviewPage } from './review/ReviewPage'
import { SetForAllPage } from './review/SetForAllPage'
import { FilePage } from './sources/FilePage'
import { PastePage } from './sources/PastePage'
import { PhotosPage } from './sources/PhotosPage'
import { PlaylistPage, ReadingPlaylistPage } from './sources/PlaylistPage'
import { ReadingPage, ReadingSpinner } from './sources/ReadingPage'
import { ReadingPhotosPage } from './sources/ReadingPhotosPage'
import type { PhotoPage } from './sources/usePhotoPages'
import { TabPage } from './TabPage'
import { useFreshPress } from './useFreshPress'
import { useLatest } from '../../ui/useLatest'
import { useImport, type ImportSession } from './useImport'

function titleOf(page: ImportPage): string {
  switch (page.name) {
    case 'source':
    case 'reading':
    case 'done':
      return IMPORT_TUNES
    case 'permission':
      if (page.kind === 'photos') return PHOTOS
      return page.list.source === 'file' ? FILE : PASTE
    case 'photos':
      return PHOTOS
    case 'paste':
      return PASTE
    case 'link':
      return PLAYLIST_LINK
    case 'sheets':
      return GOOGLE_SHEETS
    case 'file':
      return FILE
    case 'tab':
      return CHOOSE_A_TAB
    case 'columns':
      return COLUMNS
    case 'review':
      return REVIEW
    case 'edit':
      return EDIT_TUNE_TITLE
    case 'set_for_all':
      return SET_FOR_ALL
  }
}

/** What a screen reader hears as the page takes the focus: what it does now, or its title. */
function spokenNameOf({ page, lookup, photos, playlist }: ImportSession): string {
  if (page.name === 'done') return importDoneTitle(page.added, page.merged)
  if (page.name !== 'reading') return titleOf(page)
  switch (page.what) {
    case 'links':
      return lookup ? LOOKING_UP_LINKS : titleOf(page)
    case 'text':
      return READING_LIST
    case 'playlist':
      return playlist.part ? titleOf(page) : READING_PLAYLIST
    case 'photos': {
      const place = photos.placeRead
      return place === null ? titleOf(page) : readingPageText(place + 1, photos.pages.length)
    }
  }
}

// The pages between these are wide too, so the sheet keeps its size from one to the next.
const WIDE_PAGES: ReadonlySet<ImportPage['name']> = new Set([
  'photos',
  'permission',
  'paste',
  'link',
  'sheets',
  'file',
  'reading',
  'tab',
  'columns',
  'review',
])

// Pages of the review: their changes apply at once, and Done leads back.
const REVIEW_SUBPAGES: ReadonlySet<ImportPage['name']> = new Set(['edit', 'set_for_all'])

/** The page's main action, or none for a page whose content leads on. */
function primaryOf(session: ImportSession): SheetPrimary | undefined {
  const { page, review, photos } = session
  switch (page.name) {
    case 'permission':
      return { label: ALLOW_AND_CONTINUE, onPress: session.allowAI }
    case 'photos':
      return { label: CONTINUE, onPress: photos.read, isDisabled: !photos.canContinue }
    case 'reading':
      // The reads lead on by themselves, unless a page gave nothing.
      return page.what === 'photos' && photos.canReview
        ? { label: CONTINUE, onPress: photos.review }
        : undefined
    case 'paste':
      return {
        label: CONTINUE,
        onPress: session.readPaste,
        isDisabled: session.text.trim() === '',
      }
    case 'link':
      return {
        label: CONTINUE,
        onPress: session.playlist.read,
        isDisabled: !session.playlist.canRead,
      }
    case 'file':
      return {
        label: CONTINUE,
        onPress: session.goForward,
        isDisabled: !session.canGoForward,
      }
    case 'sheets':
      // Only for the sheet that Back left, as Google's button leads on to a new one.
      return session.canGoForward ? { label: CONTINUE, onPress: session.goForward } : undefined
    case 'columns':
      return {
        label: CONTINUE,
        onPress: session.importColumns,
        isDisabled: !session.canImportColumns,
      }
    case 'review':
      return {
        label: writeTunesLabel(review.addCount, review.mergeCount),
        onPress: review.add,
        isDisabled: primaryDisabled(session.canAdd, review.pending),
      }
    case 'edit':
    case 'set_for_all':
      return { label: DONE, onPress: session.back }
    case 'done':
      return { label: IMPORT_ANOTHER_LIST, onPress: session.restart }
    default:
      return undefined
  }
}

/** The button beside the main action, or null for a page whose changes apply at once. */
function cancelOf({
  page,
  cancel,
  refuseAI,
  review,
}: ImportSession): (SheetCancel & { onPress: () => void }) | null {
  if (REVIEW_SUBPAGES.has(page.name)) return null
  if (page.name === 'permission') return { label: NOT_NOW, onPress: refuseAI }
  return {
    label: page.name === 'done' ? DONE : undefined,
    onPress: cancel,
    isDisabled: review.pending,
  }
}

/**
 * Imports a list of tunes: choose where it comes from, give it, review one row per tune, then add
 * the checked rows in one write.
 */
export function ImportSheet({
  open,
  entry,
  onClosed,
}: {
  open: boolean
  entry: ImportEntry
  onClosed: () => void
}) {
  const session = useImport(open, entry)
  const premium = usePremiumSheet()
  const { page, review, hasData } = session
  const { pending } = review
  const isFreshPress = useFreshPress(page.name)
  const primary = primaryOf(session)
  const cancel = cancelOf(session)
  const isReviewSubpage = REVIEW_SUBPAGES.has(page.name)
  const visits = useRef<PageVisits>({ scrollOffsets: new WeakMap(), left: null })
  const isReadWithoutAI = page.name === 'review' && page.isReadWithoutAI === true
  const noteId = useId()
  const isPhone = useFrame() === 'phone'
  let accessory: ReactNode = null
  if (page.name === 'review') accessory = <LeftToChoose count={session.leftToChoose} />
  if (page.name === 'sheets' && isPhone) accessory = <ContinueWithGoogle sheets={session.sheets} />
  return (
    <Sheet
      isOpen={open && !session.closing && !session.sheets.isAway}
      onOpenChange={(next) => {
        if (!next) session.dismiss()
      }}
      title={titleOf(page)}
      height="full"
      wide={WIDE_PAGES.has(page.name)}
      fillsHeight={page.name === 'permission'}
      locked={hasData || pending}
      asksOnBack={hasData}
      // The question's two answers fill the footer.
      onBack={page.name === 'permission' ? session.back : undefined}
      tertiary={
        session.canGoBack && !isReviewSubpage && page.name !== 'permission'
          ? { label: BACK, icon: ChevronLeft, onPress: session.back, isDisabled: pending }
          : undefined
      }
      cancel={
        cancel && {
          ...cancel,
          onPress: () => {
            if (isFreshPress()) cancel.onPress()
          },
        }
      }
      primary={
        primary && {
          ...primary,
          onPress: (track) => (isFreshPress() ? primary.onPress(track) : undefined),
        }
      }
      accessory={accessory}
      onClosed={() => {
        // Only hidden, for as long as Google's windows are open.
        if (session.sheets.isAway) {
          session.sheets.onHidden()
          return
        }
        onClosed()
        // Only now, as the plan's checkout must never open under another sheet.
        if (session.wantsPremium) premium.open('ai_reads', 'view_plan')
      }}
    >
      <PageContent
        key={page.name}
        name={spokenNameOf(session)}
        noteId={isReadWithoutAI ? noteId : undefined}
        isDropTarget={session.isDraggingFiles}
        page={page}
        visits={visits}
      >
        <ErrorLine key={session.refusalId} error={session.error} place="sheet" />
        {isReadWithoutAI && (
          <div id={noteId}>
            <ImportNote text={NOT_READ_BY_AI} />
          </div>
        )}
        <CurrentPage session={session} />
      </PageContent>
    </Sheet>
  )
}

/** Where the person was on the pages that they left. */
interface PageVisits {
  /** How far each page was scrolled when it was left. */
  scrollOffsets: WeakMap<ImportPage, number>
  /** The page that was left last. */
  left: ImportPage | null
}

/** Keep where a page was as it is left. Reads the page only then, as it can change while shown. */
function markLeft(visits: PageVisits, page: RefObject<ImportPage>, scrollOffset: number) {
  visits.scrollOffsets.set(page.current, scrollOffset)
  visits.left = page.current
}

/**
 * One page's content. As it replaces another page, it takes the focus, so a second Enter meant
 * for the page before does nothing, and a screen reader hears `name`. A page that Back returns
 * to shows where it was scrolled to, and the button that opened the page just left has the focus.
 */
function PageContent({
  name,
  noteId,
  isDropTarget,
  page,
  visits,
  children,
}: {
  name: string
  /** The id of a note that a screen reader reads after the name. */
  noteId?: string
  isDropTarget: boolean
  page: ImportPage
  visits: RefObject<PageVisits>
  children: ReactNode
}) {
  const content = useRef<HTMLDivElement>(null)
  // A change on the page replaces its object, and must not move the scroll.
  const pageRef = useLatest(page)
  /** The mark of the button that opened the page left before this one. Undefined until read. */
  const openerRef = useRef<string | null>(undefined)
  // Before the focus moves, so the button that gets it is scrolled to only when it is out of view.
  useLayoutEffect(() => {
    const element = content.current
    if (!element) return
    const visited = visits.current
    scrollerOf(element).scrollTop = visited.scrollOffsets.get(pageRef.current) ?? 0
    return () => markLeft(visited, pageRef, scrollerOf(element).scrollTop)
  }, [pageRef, visits])
  useLayoutEffect(() => {
    const element = content.current
    // Once for each mount: React can run effects twice, and the cleanup between them leaves this
    // page too.
    if (openerRef.current === undefined) {
      openerRef.current = visits.current.left && openerMark(visits.current.left)
    }
    const mark = openerRef.current
    const sheet = element?.closest('[role=dialog]')
    const holdsFocus = (node?: Element | null) => node?.contains(document.activeElement) ?? false
    const focusPage = () => {
      const opener = mark && element?.querySelector<HTMLElement>(`[${OPENER}="${mark}"]`)
      if (opener) {
        opener.focus({ preventScroll: true })
        opener.scrollIntoView({ block: 'nearest' })
      } else element?.focus({ preventScroll: true })
    }
    // As the sheet opens, the focus is still on the page behind it, and the sheet moves it.
    if (holdsFocus(sheet)) focusPage()
    else {
      // A question that led to this page gives the focus back to the button that asked, which can
      // now be this page's Add.
      moveFocusAfterDialog(() => {
        if (isFocusLost() || (holdsFocus(sheet) && !holdsFocus(element))) focusPage()
      })
    }
  }, [visits])
  return (
    <div
      ref={content}
      role="group"
      aria-label={name}
      aria-describedby={noteId}
      tabIndex={-1}
      data-pane-focus
      className={`rounded-(--radius) ${isDropTarget ? 'ring-accent ring-2' : ''} ${
        page.name === 'permission' ? 'flex grow flex-col' : ''
      }`}
    >
      {children}
    </div>
  )
}

const NO_PHOTOS: readonly PhotoPage[] = []

function CurrentPage({ session }: { session: ImportSession }) {
  const { page, photos } = session
  // The same function while the photos stay, as a new one would draw every row again.
  const drawCrop = useCallback(
    (pageId: number, position: PagePosition) => {
      const image = photos.pages.find(({ id }) => id === pageId)?.image
      return image ? <LineCrop image={image} position={position} /> : null
    },
    [photos.pages],
  )
  return <PhotoCropContext value={drawCrop}>{contentOf(page, session)}</PhotoCropContext>
}

/** What a page of the import reads. */
type ReadKind = Extract<ImportPage, { name: 'reading' }>['what']

function readingContentOf(what: ReadKind, session: ImportSession): ReactNode {
  switch (what) {
    case 'links':
      return <ReadingPage progress={session.lookup} />
    case 'photos':
      return <ReadingPhotosPage photos={session.photos} onGetPremium={session.getPremium} />
    case 'playlist':
      return <ReadingPlaylistPage playlist={session.playlist} />
    case 'text':
      return <ReadingSpinner text={READING_LIST} />
  }
}

function contentOf(page: ImportPage, session: ImportSession): ReactNode {
  switch (page.name) {
    case 'source':
      return (
        <ImportSourcePage
          photos={session.photos}
          onGetPremium={session.getPremium}
          onChoose={session.openSource}
        />
      )
    case 'permission':
      return (
        <PermissionPage
          kind={page.kind}
          allowance={session.photos.allowance}
          awaitsFreeLimit={session.photos.awaitsFreeLimit}
        />
      )
    case 'photos':
      return (
        <PhotosPage
          photos={session.photos}
          onFiles={session.openFiles}
          onGetPremium={session.getPremium}
        />
      )
    case 'paste':
      return <PastePage text={session.text} onChange={session.setText} />
    case 'file':
      return <FilePage fileRead={session.fileRead} onFiles={session.openFiles} />
    case 'link':
      return <PlaylistPage playlist={session.playlist} />
    case 'reading':
      return readingContentOf(page.what, session)
    case 'tab':
      return <TabPage title={page.title} workbook={page.workbook} onChoose={session.chooseTab} />
    case 'columns':
      return (
        page.choices && (
          <ColumnsPage
            table={page.table}
            choices={page.choices}
            onChange={session.changeColumn}
            onHasColumnNames={session.setHasColumnNames}
          />
        )
      )
    case 'review':
      return (
        <ReviewPage
          review={session.review}
          source={page.source}
          playlistService={page.playlistService}
          photos={page.source === 'photo' ? session.photos.pages : NO_PHOTOS}
          columnsPage={page.columns}
          tableRows={page.tableRows}
          onChangeColumn={session.changeColumn}
          onHasColumnNames={session.setHasColumnNames}
          onEdit={session.editTune}
          onSetForAll={session.openSetForAll}
        />
      )
    case 'edit': {
      const row = session.review.rows.find(({ key }) => key === page.row)
      return row && <EditFoundTunePage row={row} review={session.review} />
    }
    case 'set_for_all':
      return <SetForAllPage review={session.review} />
    case 'done':
      return <DonePage added={page.added} merged={page.merged} />
    case 'sheets':
      return <SheetsPage sheets={session.sheets} />
  }
}
