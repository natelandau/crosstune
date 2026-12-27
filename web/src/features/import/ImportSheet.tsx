import { ChevronLeft } from 'lucide-react'
import { useLayoutEffect, useRef, useState, type ReactNode, type RefObject } from 'react'
import type { ImportEntry } from '../../usage/events'
import { Button } from '../../ui/Button'
import { BACK, CONTINUE, DONE } from '../../ui/confirmCopy'
import { moveFocusAfterDialog } from '../../ui/dialogFocus'
import { ErrorLine } from '../../ui/ErrorLine'
import { FieldRow } from '../../ui/form/FieldRow'
import { Group } from '../../ui/form/Group'
import { TextField } from '../../ui/form/TextField'
import { scrollerOf } from '../../ui/edgeScroll'
import { isFocusLost } from '../../ui/paneFocus'
import { PressableRow } from '../../ui/PressableRow'
import { Sheet, type SheetPrimary } from '../../ui/Sheet'
import { primaryDisabled } from '../../ui/sheetPrimary'
import { EDIT_TUNE_TITLE } from '../tune/tuneFormCopy'
import { ImportHelp } from './ImportHelp'
import { ImportSourcePage } from './ImportSourcePage'
import {
  CHOOSE_A_TAB,
  CHOOSE_FILE_BUTTON,
  COLUMNS,
  FILE,
  GOOGLE_SHEETS,
  IMPORT_ANOTHER_LIST,
  IMPORT_HELP_URL,
  IMPORT_TUNES,
  NOTHING_LEFT_TO_CHOOSE,
  PASTE,
  PASTE_LABEL,
  PASTE_PLACEHOLDER,
  PHOTOS,
  PLAYLIST_LINK,
  RECORDINGS_NOTE,
  REVIEW,
  SET_FOR_ALL,
  WHAT_CAN_I_PASTE,
  importDoneTitle,
  leftToChooseText,
  photoPageName,
  writeTunesLabel,
} from './importCopy'
import type { ImportPage } from './importPages'
import { OPENER, openerMark } from './openerMark'
import { IMPORT_FILE_TYPES } from './openImportFile'
import { DonePage } from './review/DonePage'
import { EditFoundTunePage } from './review/EditFoundTunePage'
import { ReviewPage } from './review/ReviewPage'
import { SetForAllPage } from './review/SetForAllPage'
import { targetLabel } from './table/targets'
import { useFreshPress } from './useFreshPress'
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
        isDisabled: primaryDisabled(review.canAdd, review.pending),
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
      wide={page.name === 'review'}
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
      accessory={page.name === 'review' && <LeftToChoose count={review.leftToChoose} />}
      onClosed={onClosed}
    >
      <PageContent
        key={page.name}
        name={page.name === 'done' ? importDoneTitle(page.added, page.merged) : titleOf(page)}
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

/** Says how many answers Add waits for, and for a screen reader also that none is left. */
function LeftToChoose({ count }: { count: number }) {
  const [wasAsked, setWasAsked] = useState(count > 0)
  if (count > 0 && !wasAsked) setWasAsked(true)
  return (
    // It stays on the page with no text, as a screen reader hears only a change to it.
    <p role="status" className={count > 0 ? 't-secondary text-secondary' : 'sr-only'}>
      {count > 0 ? leftToChooseText(count) : wasAsked && NOTHING_LEFT_TO_CHOOSE}
    </p>
  )
}

/** Where the person was on the pages that they left. */
interface PageVisits {
  /** How far each page was scrolled when it was left. */
  scrollOffsets: WeakMap<ImportPage, number>
  /** The page that was left last. */
  left: ImportPage | null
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
  /** The mark of the button that opened the page left before this one. Undefined until read. */
  const openerRef = useRef<string | null>(undefined)
  // Before the focus moves, so the button that gets it is scrolled to only when it is out of view.
  useLayoutEffect(() => {
    const element = content.current
    if (!element) return
    const visited = visits.current
    scrollerOf(element).scrollTop = visited.scrollOffsets.get(page) ?? 0
    return () => {
      visited.scrollOffsets.set(page, scrollerOf(element).scrollTop)
      visited.left = page
    }
  }, [page, visits])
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
      return <PastePage session={session} />
    case 'file':
      return <FilePage session={session} />
    case 'tab':
      return (
        <Group>
          {page.workbook.tabs.map((tab, index) => (
            <PressableRow key={index} chevron onPress={() => session.chooseTab(index)}>
              <span className="min-w-0 flex-1 wrap-break-word">{tab.name}</span>
            </PressableRow>
          ))}
        </Group>
      )
    case 'columns':
      return (
        <Group>
          {session.columns.map(({ target }, column) => (
            <FieldRow
              key={column}
              label={columnTitle(page.table.rows, page.headerRow, column)}
              value={targetLabel(target)}
            />
          ))}
        </Group>
      )
    case 'review':
      return (
        <ReviewPage
          review={session.review}
          isPasted={page.source === 'paste'}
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
    case 'link':
    case 'sheets':
    case 'reading':
      return null
  }
}

/** The column's name, or its first value in a table without names. */
function columnTitle(rows: readonly string[][], headerRow: number | null, column: number): string {
  const name = headerRow === null ? '' : (rows[headerRow]?.[column] ?? '')
  return name || (rows.find((row) => row[column])?.[column] ?? '')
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

function PastePage({ session }: { session: ImportSession }) {
  return (
    <>
      <Group>
        <TextField
          standalone
          multiline
          rows={10}
          label={PASTE_LABEL}
          placeholder={PASTE_PLACEHOLDER}
          value={session.text}
          onChange={session.setText}
          autoFocus
        />
      </Group>
      <ImportHelp label={WHAT_CAN_I_PASTE} href={IMPORT_HELP_URL} />
      <p className="t-secondary text-secondary px-4 pt-2">{RECORDINGS_NOTE}</p>
    </>
  )
}

function FilePage({ session }: { session: ImportSession }) {
  const picker = useRef<HTMLInputElement>(null)
  return (
    <div className="pt-4">
      <Button
        label={CHOOSE_FILE_BUTTON}
        work={session.fileRead}
        showDone={false}
        onPress={() => picker.current?.click()}
      />
      {/* The native picker cannot be styled, so it hides behind the button, out of the tab
          order and the tree, which the button already names. */}
      <input
        ref={picker}
        type="file"
        accept={IMPORT_FILE_TYPES}
        hidden
        aria-hidden
        tabIndex={-1}
        onChange={(event) => {
          const files = [...(event.target.files ?? [])]
          event.target.value = ''
          session.openFiles(files)
        }}
      />
    </div>
  )
}
