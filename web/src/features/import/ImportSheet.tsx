import { ChevronLeft } from 'lucide-react'
import { useLayoutEffect, useRef, type ReactNode, type RefObject } from 'react'
import type { ImportEntry } from '../../usage/events'
import { BACK, CONTINUE, DONE } from '../../ui/confirmCopy'
import { moveFocusAfterDialog } from '../../ui/dialogFocus'
import { ErrorLine } from '../../ui/ErrorLine'
import { FieldRow } from '../../ui/form/FieldRow'
import { Group } from '../../ui/form/Group'
import { TextField } from '../../ui/form/TextField'
import { scrollerOf } from '../../ui/edgeScroll'
import { isFocusLost } from '../../ui/paneFocus'
import { Sheet, type SheetPrimary } from '../../ui/Sheet'
import { primaryDisabled } from '../../ui/sheetPrimary'
import { EDIT_TUNE_TITLE } from '../tune/tuneFormCopy'
import { ColumnsPage } from './ColumnsPage'
import { ImportSourcePage } from './ImportSourcePage'
import {
  CHOOSE_A_TAB,
  COLUMNS,
  FILE,
  GOOGLE_SHEETS,
  IMPORT_ANOTHER_LIST,
  IMPORT_TUNES,
  LOOKING_UP_LINKS,
  PASTE,
  PHOTOS,
  PLAYLIST_LINK,
  PLAYLIST_LINK_PLACEHOLDER,
  REVIEW,
  SET_FOR_ALL,
  importDoneTitle,
  photoPageName,
  writeTunesLabel,
} from './importCopy'
import type { ImportPage } from './importPages'
import { OPENER, openerMark } from './openerMark'
import { LeftToChoose } from './LeftToChoose'
import { DonePage } from './review/DonePage'
import { EditFoundTunePage } from './review/EditFoundTunePage'
import { ReviewPage } from './review/ReviewPage'
import { SetForAllPage } from './review/SetForAllPage'
import { FilePage } from './sources/FilePage'
import { PastePage } from './sources/PastePage'
import { ReadingPage } from './sources/ReadingPage'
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
      return page.kind === 'photos' ? PHOTOS : PASTE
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
function spokenNameOf({ page, lookup }: ImportSession): string {
  if (page.name === 'done') return importDoneTitle(page.added, page.merged)
  return page.name === 'reading' && lookup ? LOOKING_UP_LINKS : titleOf(page)
}

// The pages between these are wide too, so the sheet keeps its size from one to the next.
const WIDE_PAGES: ReadonlySet<ImportPage['name']> = new Set([
  'paste',
  'file',
  'reading',
  'tab',
  'columns',
  'review',
])

/** The page's main action, or none for a page whose content leads on. */
function primaryOf(session: ImportSession): SheetPrimary | undefined {
  const { page, review } = session
  switch (page.name) {
    case 'paste':
      return {
        label: CONTINUE,
        onPress: session.readPaste,
        isDisabled: session.text.trim() === '',
      }
    case 'file':
      return {
        label: CONTINUE,
        onPress: () => void session.goForward(),
        isDisabled: !session.canGoForward,
      }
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
  const { page, review, hasData } = session
  const { pending } = review
  const isFreshPress = useFreshPress(page.name)
  const primary = primaryOf(session)
  // A page of the review: its changes apply at once, and Done leads back.
  const isReviewSubpage = page.name === 'edit' || page.name === 'set_for_all'
  const visits = useRef<PageVisits>({ scrollOffsets: new WeakMap(), left: null })
  return (
    <Sheet
      isOpen={open && !session.closing}
      onOpenChange={(next) => {
        if (!next) session.dismiss()
      }}
      title={titleOf(page)}
      height="full"
      wide={WIDE_PAGES.has(page.name)}
      locked={hasData || pending}
      asksOnBack={hasData}
      tertiary={
        session.canGoBack && !isReviewSubpage
          ? { label: BACK, icon: ChevronLeft, onPress: session.back, isDisabled: pending }
          : undefined
      }
      cancel={
        isReviewSubpage
          ? null
          : {
              label: page.name === 'done' ? DONE : undefined,
              onPress: session.cancel,
              isDisabled: pending,
            }
      }
      primary={
        primary && {
          ...primary,
          onPress: (track) => (isFreshPress() ? primary.onPress(track) : undefined),
        }
      }
      accessory={page.name === 'review' && <LeftToChoose count={session.leftToChoose} />}
      onClosed={onClosed}
    >
      <PageContent
        key={page.name}
        name={spokenNameOf(session)}
        isDropTarget={session.isDraggingFiles}
        page={page}
        visits={visits}
      >
        <ErrorLine key={session.refusalId} error={session.error} place="sheet" />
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
  isDropTarget,
  page,
  visits,
  children,
}: {
  name: string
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
      tabIndex={-1}
      data-pane-focus
      className={`rounded-(--radius) ${isDropTarget ? 'ring-accent ring-2' : ''}`}
    >
      {children}
    </div>
  )
}

function CurrentPage({ session }: { session: ImportSession }) {
  const { page } = session
  switch (page.name) {
    case 'source':
      return <ImportSourcePage onChoose={session.openSource} />
    case 'photos':
      return <PhotosPage photos={session.photos} />
    case 'paste':
      return <PastePage text={session.text} onChange={session.setText} />
    case 'file':
      return <FilePage fileRead={session.fileRead} onFiles={session.openFiles} />
    case 'link':
      return <PlaylistLinkPage link={session.playlistLink} onChange={session.setPlaylistLink} />
    case 'reading':
      return <ReadingPage progress={session.lookup} />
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
          isPasted={page.source === 'paste'}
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
    case 'permission':
    case 'sheets':
      return null
  }
}

function PhotosPage({ photos }: { photos: readonly File[] }) {
  if (photos.length === 0) return null
  return (
    <Group>
      {photos.map((photo, index) => (
        <FieldRow key={index} label={photoPageName(index)} value={photo.name} />
      ))}
    </Group>
  )
}

/** Holds the link of the playlist to import. */
function PlaylistLinkPage({ link, onChange }: { link: string; onChange: (link: string) => void }) {
  return (
    <Group>
      <TextField
        standalone
        inputMode="url"
        label={PLAYLIST_LINK}
        placeholder={PLAYLIST_LINK_PLACEHOLDER}
        value={link}
        onChange={onChange}
      />
    </Group>
  )
}
