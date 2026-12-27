import { ChevronLeft } from 'lucide-react'
import { Fragment, useLayoutEffect, useRef, type ReactNode } from 'react'
import type { ImportEntry } from '../../usage/events'
import { LIST_LIMITS, TUNE_LIMITS } from '../../api/vocabulary'
import { Button } from '../../ui/Button'
import { BACK, CONTINUE, DONE } from '../../ui/confirmCopy'
import { moveFocusAfterDialog } from '../../ui/dialogFocus'
import { ErrorLine } from '../../ui/ErrorLine'
import { Checkbox } from '../../ui/form/Checkbox'
import { FieldRow } from '../../ui/form/FieldRow'
import { Group } from '../../ui/form/Group'
import { Picker } from '../../ui/form/Picker'
import { StatusSegmentedControl } from '../../ui/form/StatusSegmentedControl'
import { TextField } from '../../ui/form/TextField'
import { isFocusLost } from '../../ui/paneFocus'
import { PressableRow } from '../../ui/PressableRow'
import { Sheet, type SheetPrimary } from '../../ui/Sheet'
import { primaryDisabled } from '../../ui/sheetPrimary'
import { LIST_NAME_LABEL } from '../lists/listsCopy'
import { TITLE_FIELD } from '../tune/tuneFormCopy'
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
  IMPORT_LIST_LABEL,
  IMPORT_STATUS_LABEL,
  IMPORT_TUNES,
  NEW_IMPORT_LIST,
  NO_IMPORT_LIST,
  OVER_LIMIT_NOTE,
  PASTE,
  PASTE_LABEL,
  PASTE_PLACEHOLDER,
  PHOTOS,
  PLAYLIST_LINK,
  RECORDINGS_NOTE,
  REVIEW,
  SHORTENED_NOTE,
  WHAT_CAN_I_PASTE,
  addTunesLabel,
  includeLabel,
  leftToChooseText,
  mixedStatusHelp,
  photoPageName,
  tunesAddedTitle,
} from './importCopy'
import type { ImportPage } from './importPages'
import { IMPORT_FILE_TYPES } from './openImportFile'
import type { ReviewRow } from './review/reviewModel'
import { NEW_LIST, type ReviewSession } from './review/useReview'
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
        label: addTunesLabel(review.addCount),
        onPress: review.add,
        isDisabled: primaryDisabled(review.canAdd, review.pending),
      }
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
  return (
    <Sheet
      isOpen={open && !session.closing}
      onOpenChange={(next) => {
        if (!next) session.dismiss()
      }}
      title={titleOf(page)}
      height="full"
      locked={hasData || pending}
      asksOnBack={hasData}
      tertiary={
        session.canGoBack
          ? { label: BACK, icon: ChevronLeft, onPress: session.back, isDisabled: pending }
          : undefined
      }
      cancel={{
        label: page.name === 'done' ? DONE : undefined,
        onPress: session.cancel,
        isDisabled: pending,
      }}
      primary={
        primary && {
          ...primary,
          onPress: (track) => (isFreshPress() ? primary.onPress(track) : undefined),
        }
      }
      accessory={
        page.name === 'review' && (
          <p role="status" className="t-secondary text-secondary empty:hidden">
            {review.leftToChoose > 0 && leftToChooseText(review.leftToChoose)}
          </p>
        )
      }
      onClosed={onClosed}
    >
      <PageContent
        key={page.name}
        name={page.name === 'done' ? tunesAddedTitle(page.added) : titleOf(page)}
        isDropTarget={session.isDraggingFiles}
      >
        <ErrorLine key={session.refusalId} error={session.error} place="sheet" />
        <CurrentPage session={session} />
      </PageContent>
    </Sheet>
  )
}

/**
 * One page's content. As it replaces another page, it takes the focus, so a second Enter meant
 * for the page before does nothing, and a screen reader hears `name`.
 */
function PageContent({
  name,
  isDropTarget,
  children,
}: {
  name: string
  isDropTarget: boolean
  children: ReactNode
}) {
  const content = useRef<HTMLDivElement>(null)
  useLayoutEffect(() => {
    const element = content.current
    const sheet = element?.closest('[role=dialog]')
    const holdsFocus = (node?: Element | null) => node?.contains(document.activeElement) ?? false
    const focusPage = () => element?.focus({ preventScroll: true })
    // As the sheet opens, the focus is still on the page behind it, and the sheet moves it.
    if (holdsFocus(sheet)) focusPage()
    else {
      // A question that led to this page gives the focus back to the button that asked, which can
      // now be this page's Add.
      moveFocusAfterDialog(() => {
        if (isFocusLost() || (holdsFocus(sheet) && !holdsFocus(element))) focusPage()
      })
    }
  }, [])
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
      return <ReviewPage review={session.review} isPasted={page.source === 'paste'} />
    case 'done':
      return <h3 className="t-heading px-4 pt-8 text-center">{tunesAddedTitle(page.added)}</h3>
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

function ReviewPage({ review, isPasted }: { review: ReviewSession; isPasted: boolean }) {
  const { rows, dropped, status } = review
  const showsHelp =
    isPasted && (rows.length === 0 || dropped > 0 || rows.some((row) => row.shortened))
  return (
    <>
      <Group
        header={IMPORT_STATUS_LABEL}
        plain
        footer={status === null ? mixedStatusHelp(rows.length) : undefined}
      >
        <StatusSegmentedControl
          label={IMPORT_STATUS_LABEL}
          value={status}
          onChange={review.setStatusForAll}
        />
      </Group>
      <Group>
        <Picker
          label={IMPORT_LIST_LABEL}
          value={review.listKey}
          emptyLabel={NO_IMPORT_LIST}
          options={[
            { id: NEW_LIST, label: NEW_IMPORT_LIST },
            ...review.lists.map((list) => ({ id: list.id, label: list.name })),
          ]}
          onChange={review.setListKey}
        />
        {review.listKey === NEW_LIST && (
          <TextField
            label={LIST_NAME_LABEL}
            value={review.listName}
            maxLength={LIST_LIMITS.name}
            onChange={review.setListName}
          />
        )}
      </Group>
      {dropped > 0 && <p className="t-secondary text-secondary px-4 pt-4">{OVER_LIMIT_NOTE}</p>}
      {showsHelp && <ImportHelp label={WHAT_CAN_I_PASTE} href={IMPORT_HELP_URL} />}
      {rows.length > 0 && (
        <Group>
          {rows.map((row) => (
            <ReviewTuneRow key={row.key} row={row} review={review} />
          ))}
        </Group>
      )}
    </>
  )
}

function ReviewTuneRow({ row, review }: { row: ReviewRow; review: ReviewSession }) {
  const { source } = row.tune
  const title = row.tune.title.trim()
  const notes = [
    ...(source !== '' && source !== title ? [source] : []),
    ...(row.shortened ? [SHORTENED_NOTE] : []),
  ]
  return (
    <div className="flex items-start ps-1">
      <Checkbox
        label={includeLabel(title || source)}
        isSelected={row.included}
        onChange={(included) => review.setIncluded(row.key, included)}
      />
      <div className="min-w-0 flex-1">
        <TextField
          standalone
          label={TITLE_FIELD}
          value={row.tune.title}
          maxLength={TUNE_LIMITS.title}
          onChange={(title) => review.changeTune(row.key, { title })}
        />
        {notes.length > 0 && (
          <p className="t-secondary text-secondary -mt-2 ps-4 pe-4 pb-2 break-words">
            {notes.map((note, index) => (
              <Fragment key={note}>
                {index > 0 && <span aria-hidden> · </span>}
                <span>{note}</span>
              </Fragment>
            ))}
          </p>
        )}
      </div>
    </div>
  )
}
