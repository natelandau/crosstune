import { Ellipsis, Plus } from 'lucide-react'
import {
  addTransitionType,
  startTransition,
  use,
  useEffect,
  useMemo,
  useRef,
  useState,
  ViewTransition,
  type ReactNode,
} from 'react'
import { useLocation } from 'react-router'
import { useDb } from '../../db/DbProvider'
import type { StorageUsage } from '../../db/meta'
import { useStorage } from '../../db/useStorage'
import type { LocalRecordingLink } from '../../db/types'
import { lyricOpening } from '../lyrics/lyricLines'
import type { RecordingView } from '../recordings/useRecordings'
import { useLocalOnlyRows } from '../recordings/useRecordingRow'
import { ADD_RECORDING, RECORD } from './tuneMediaCopy'
import {
  ADD_LYRICS,
  ADD_SCAN,
  ADDING_SCAN,
  ADD_TO_LIST_TITLE,
  LYRICS_SECTION,
  NOTES_SECTION,
  OPEN_LYRICS,
  RECORDINGS_SECTION,
  SCANS_SECTION,
} from './tuneScreenCopy'
import { useTuneMedia } from './useTuneMedia'
import { TuneQueueStartContext, useStartTune } from '../player/usePlaybackQueue'
import { useRecordingHeldBack } from '../player/useRecordingHeldBack'
import { RecordingsLine } from './RecordingsLine'
import { useTuneScreen, type TuneScreenData } from './useTuneScreen'
import { DELETING } from '../../ui/confirmCopy'
import { MORE_ACTIONS } from '../../ui/menuCopy'
import { useLeaveTo, useLeaveWhenMissing } from '../../layout/backHistory'
import { FindRecordingsSheet } from '../links/FindRecordingsSheet'
import { PasteLinkSheet } from '../links/PasteLinkSheet'
import { LyricsReader } from '../lyrics/LyricsReader'
import { useFrame } from '../../platform/frame'
import { useStampedDensity } from '../../platform/density'
import { ListPickerSheet } from '../selection/ListPickerSheet'
import { useDetailPage } from '../../layout/Columns'
import { PageBack } from '../../layout/PageBack'
import { PaneBar } from '../../layout/PaneBar'
import { RECORD_UNAVAILABLE, useRecordLauncher } from '../../app/recordLauncher'
import { Button } from '../../ui/Button'
import { IconButton } from '../../ui/IconButton'
import { useConfirm, useConfirmWithOption } from '../../ui/Confirm'
import { useToast } from '../../ui/Toast'
import { useFailureReport } from '../../ui/useFailureReport'
import { ErrorLine } from '../../ui/ErrorLine'
import { Menu } from '../../ui/Menu'
import { menuEntries } from '../../ui/sharedActions'
import { LISTS_GROUP } from './attributeCopy'
import { isFresh, takeFresh } from './freshTune'
import { useTuneFormLauncher } from './formLauncher'
import { LinkRow, MediaList, RecordingRow } from './MediaRow'
import { NO_INSTRUMENTS } from '../settings/useInstruments'
import { TuneNotesField } from './TuneNotesField'
import { FirstRecordingCard } from './FirstRecordingCard'
import { LinkRecordingSheet } from './LinkRecordingSheet'
import { PageSection } from '../../ui/PageSection'
import { GrowingList } from '../../ui/GrowingList'
import { ZoomOrigin } from '../../ui/ZoomOrigin'
import { PressableRow } from '../../ui/PressableRow'
import { useFocusAfterOverlay } from '../../ui/useFocusAfterOverlay'
import { useFocusWhenReplaced } from '../../ui/useFocusWhenReplaced'
import { TuneHeader } from './TuneHeader'
import { TuneDetails } from './TuneDetails'
import { TuneLists } from './TuneLists'
import { TUNE_COLUMN } from './tuneColumn'
import { DateAddedLine } from '../../ui/attributes/DateAddedLine'
import { isQuietPick } from './tunePick'
import { useTuneScans, type TuneScansParts } from './useTuneScans'
import { ADD_SCANS } from '../scans/scanCopy'
import { TuneActionButtons } from './TuneActionButtons'
import { tunePageSections } from './tunePageSections'
import type { TuneView } from './useTune'
import { readTuneTitle, rememberTuneTitle } from './tuneTitle'
import { tipRowListNote } from '../tips/tipRowListNote'
import { useTip } from '../tips/useTip'
import { AnimatePresence, motion, useReducedMotionConfig } from 'motion/react'
import { DURATION, EASE } from '../../theme/motion'

const NO_RECORDINGS: readonly RecordingView[] = []
const NO_LINKS: readonly LocalRecordingLink[] = []

/**
 * One tune as a document, wherever it opened: the catalog, a list, recordings, or stats. Back
 * returns to `parent`, named `parentLabel`, and the page leaves for it once the tune is gone,
 * whether this page deleted it or another device did.
 *
 * Moving to another tune keeps the page on screen until the next one has read, so the column
 * never goes blank; the next page reads behind it, hidden, and replaces it in one step.
 */
export function TunePage({
  tuneId,
  parent,
  parentLabel,
}: {
  tuneId: string
  parent: string
  parentLabel: string
}) {
  const db = useDb()
  const wide = useFrame() === 'wide'
  // On phone and split the page waits for its title before it shows, so it arrives with the
  // heading the row title morphs into, and the list stays until then. Wide holds the page
  // before it on its own, below, and its list keeps the keyboard while a tune reads.
  const knownTitle = wide ? undefined : use(readTuneTitle(db, tuneId))
  const [shown, setShown] = useState(tuneId)
  const waiting = shown !== tuneId
  useDetailPage(shown)
  // React holds every later commit while a view transition runs, so a tune picked from the
  // keyboard on wide swaps in at once, and the next arrow press acts on it.
  const { state } = useLocation()
  const quiet = wide && isQuietPick(state)
  const reveal = useMemo(
    () => () => {
      // Nothing to swap. A swap-typed transition left pending lends its type to a later
      // commit, and the real swap then commits without it and never cross-fades.
      if (!waiting) return
      if (quiet) setShown(tuneId)
      else
        startTransition(() => {
          addTransitionType(SWAP)
          setShown(tuneId)
        })
    },
    [quiet, tuneId, waiting],
  )
  // One keyed list, so the page held on screen keeps its state while the next one reads.
  const documents = waiting ? [shown, tuneId] : [tuneId]
  return (
    // On phone and split a page pushes in over the list; on wide it fades in beside it, and a
    // swap to the next tune cross-fades. Any other change, including the next page mounting
    // hidden, starts no transition. Leaving never animates, so Back is a plain swap.
    <ViewTransition
      enter={quiet ? 'none' : wide ? 'tune-in' : 'push-in'}
      update={{ [SWAP]: 'tune-swap', default: 'none' }}
      exit="none"
      default="none"
    >
      <div>
        {documents.map((id) =>
          id === tuneId ? (
            <TuneDocument
              key={id}
              tuneId={id}
              parent={parent}
              parentLabel={parentLabel}
              knownTitle={knownTitle}
              current
              hidden={waiting}
              onRead={reveal}
            />
          ) : (
            <TuneDocument
              key={id}
              tuneId={id}
              parent={parent}
              parentLabel={parentLabel}
              current={false}
              onRead={noop}
            />
          ),
        )}
      </div>
    </ViewTransition>
  )
}

const SWAP = 'tune-swap'
const noop = () => {}

function TuneDocument({
  tuneId,
  parent,
  parentLabel,
  current,
  knownTitle,
  hidden = false,
  onRead,
}: {
  tuneId: string
  parent: string
  parentLabel: string
  /** True for the page of the tune the address names; false for one held while it reads. */
  current: boolean
  /** The title read before the page showed, for its heading until the attributes read. */
  knownTitle?: string | null
  hidden?: boolean
  /** Runs once the tune has read, or turned out to be gone. */
  onRead: () => void
}) {
  const db = useDb()
  const confirm = useConfirm()
  const form = useTuneFormLauncher()
  const record = useRecordLauncher()
  const leaveTo = useLeaveTo()
  const leave = () => leaveTo(parent)
  const confirmWithOption = useConfirmWithOption()
  const screen = useTuneScreen(tuneId, { confirm: confirmWithOption, leave })
  const media = useTuneMedia(tuneId, {
    recordings: screen.recordings ?? NO_RECORDINGS,
    links: screen.tune?.links ?? NO_LINKS,
    confirm,
    startRecording: record.start,
  })
  // A page held while the next one reads is about to go, so its line is no place for a failure.
  const reportLinkFailure = useFailureReport(current ? media.setError : undefined)
  const scans = useTuneScans(tuneId)
  // Read once for the Recordings section and the Link Recording sheet, rather than by each row.
  const storage = useStorage() ?? null
  const localOnlyRows = useLocalOnlyRows()
  const { ready, missing, attributes, deletingName } = screen
  // Read as the page opens, before the effect below takes the mark, and held until it is left.
  const [isNew] = useState(() => isFresh(tuneId))
  useUndoWithdrawn(
    tuneId,
    !media.empty ||
      scans.has ||
      screen.inLists.length > 0 ||
      Boolean(screen.notes?.trim()) ||
      (attributes?.hasLyrics ?? false),
  )
  const [picking, setPicking] = useState(false)
  const [reading, setReading] = useState(false)

  useEffect(() => {
    if (ready || missing) onRead()
  }, [ready, missing, onRead])

  const readTitle = attributes?.title
  useEffect(() => {
    if (readTitle !== undefined) rememberTuneTitle(db, tuneId, readTitle)
  }, [db, tuneId, readTitle])

  // A held page whose tune went away stays until the next page replaces it.
  useLeaveWhenMissing(current && missing, parent)

  const shownAttributes = ready && !deletingName ? attributes : null
  const title = shownAttributes?.title ?? deletingName ?? knownTitle ?? undefined
  const editAll = () => form.open({ tuneId })
  const addToList = () => setPicking(true)
  const more = menuEntries(screen.menuFor({ onAddToList: addToList, onEditAll: editAll }))
  const view = shownAttributes ? screen.tune : undefined
  // Off the phone More is the tune's own control on its title row.
  const moreOnTitle = useFrame() !== 'phone'
  const moreMenu = shownAttributes && (
    <Menu
      label={MORE_ACTIONS}
      trigger={<IconButton icon={Ellipsis} label={MORE_ACTIONS} />}
      items={more}
    />
  )
  // A shared transition name only where the list is hidden, so the reader zooms out of the
  // lyrics tile on phone and split. In a transition, so the zoom runs.
  const lyricsZoom = useFrame() === 'wide' ? undefined : lyricsZoomName(tuneId)
  const readLyrics = (open: boolean) => startTransition(() => setReading(open))

  const sections = shownAttributes && view && (
    <TuneSections
      tuneId={tuneId}
      view={view}
      shown={current && !hidden}
      screen={screen}
      media={media}
      scans={scans}
      storage={storage}
      localOnlyRows={localOnlyRows}
      recordAvailable={record.available}
      onRecord={() => record.start({ tuneId, source: 'tune' })}
      onAddLyrics={() => form.open({ tuneId, focus: 'lyrics' })}
      onReadLyrics={() => readLyrics(true)}
      lyricsOpen={reading}
      lyricsZoom={lyricsZoom}
      onAddToList={addToList}
    />
  )

  return (
    <div hidden={hidden} inert={hidden}>
      <PaneBar
        title={title}
        leading={<PageBack to={parent} label={parentLabel} />}
        trailing={!moreOnTitle && moreMenu}
      />
      <article>
        <TuneHeader
          tuneId={tuneId}
          view={view}
          attributes={shownAttributes}
          title={title}
          active={!hidden}
          instruments={screen.instruments}
          isNew={isNew}
          showsTip={current && !hidden}
          more={moreOnTitle ? moreMenu : undefined}
          actions={<TuneActionButtons tuneId={tuneId} media={media} />}
        />
        <div className={TUNE_COLUMN}>
          {deletingName && (
            <p role="status" className="t-secondary text-secondary pb-6">
              {DELETING}
            </p>
          )}
          <ErrorLine error={screen.error} place="inline" />
        </div>
        <div className={`${TUNE_COLUMN} pb-12`}>{sections}</div>
      </article>
      {scans.overlays}
      <ListPickerSheet
        isOpen={picking && current && !deletingName}
        onOpenChange={setPicking}
        userTuneIds={screen.pickerTuneIds}
        title={ADD_TO_LIST_TITLE}
      />
      {/* A tune gone while it reads, here or on another device, leaves nothing to read. */}
      <LyricsReader
        tuneId={tuneId}
        title={title ?? ''}
        lyrics={screen.tune?.tune.lyrics ?? null}
        isOpen={reading && current && screen.tune !== undefined && !deletingName}
        onOpenChange={readLyrics}
        zoomName={lyricsZoom}
      />
      <PasteLinkSheet
        tuneId={tuneId}
        isOpen={media.pasting && current}
        onOpenChange={media.setPasting}
      />
      <LinkRecordingSheet
        tune={{ id: tuneId, title: title ?? '' }}
        isOpen={media.linking && current && !deletingName}
        onClose={() => media.setLinking(false)}
        storage={storage}
        localOnlyRows={localOnlyRows}
        report={reportLinkFailure}
      />
      <FindRecordingsSheet
        tuneId={tuneId}
        service={media.only ?? undefined}
        isOpen={media.finding && current}
        onOpenChange={media.setFinding}
      />
    </div>
  )
}

/**
 * The add buttons side by side, sharing the row. One that leaves narrows away while the other
 * widens into its space, and one that arrives opens beside it; under reduced motion they swap
 * at once.
 */
function AddButtonRow({ buttons }: { buttons: (false | { key: string; button: ReactNode })[] }) {
  const reduceMotion = useReducedMotionConfig() ?? false
  // The row's gap stays while a button leaves, so the leaving one gives it back with an equal
  // negative end margin and the other ends at the full width with no jump. Clipped to one line
  // only while it moves, so its label never wraps mid-motion and a focus ring shows at rest.
  const away = {
    flexGrow: 0,
    opacity: 0,
    marginInlineEnd: '-0.5rem',
    overflow: 'hidden',
    whiteSpace: 'nowrap',
  }
  const transition = reduceMotion ? { duration: 0 } : { duration: DURATION.base, ease: EASE }
  return (
    <div className="flex gap-2">
      <AnimatePresence initial={false}>
        {buttons.map(
          (entry) =>
            entry && (
              <motion.div
                key={entry.key}
                className="min-w-0 basis-0"
                initial={away}
                animate={{
                  flexGrow: 1,
                  opacity: 1,
                  marginInlineEnd: '0rem',
                  transitionEnd: { overflow: 'visible', whiteSpace: 'normal' },
                }}
                exit={away}
                transition={transition}
              >
                {entry.button}
              </motion.div>
            ),
        )}
      </AnimatePresence>
    </div>
  )
}

/** The name the lyrics tile and the reader share, so the reader zooms out of the tile. */
const lyricsZoomName = (tuneId: string) => `lyrics-zoom-${tuneId}`

/**
 * Withdraws the Undo a just-created tune's toast offers once anything is added to the tune, so
 * Undo never deletes the musician's work. The page takes the tune's mark as it opens, so a
 * page left behind forgets it.
 */
function useUndoWithdrawn(tuneId: string, attached: boolean) {
  const toast = useToast()
  // A ref, so the double mount of development's strict mode keeps what the first took.
  const toastId = useRef<number | null>(null)
  useEffect(() => {
    const taken = takeFresh(tuneId)
    if (taken !== null) toastId.current = taken
  }, [tuneId])
  useEffect(() => {
    if (!attached || toastId.current === null) return
    toast.dropUndo(toastId.current)
    toastId.current = null
  }, [attached, toast])
}

/** How many lines of the lyrics their tile shows. */
const LYRICS_TILE_LINES = 4

function TuneSections({
  tuneId,
  view,
  shown,
  screen,
  media,
  scans,
  storage,
  localOnlyRows,
  recordAvailable,
  onRecord,
  onAddLyrics,
  onReadLyrics,
  lyricsOpen,
  lyricsZoom,
  onAddToList,
}: {
  tuneId: string
  view: TuneView
  /**
   * True on the page of the tune the address names once it shows. Never on a page held on screen
   * while the next tune reads, or on the next page reading behind it.
   */
  shown: boolean
  screen: TuneScreenData
  media: ReturnType<typeof useTuneMedia>
  scans: TuneScansParts
  /** The server's storage report, read once by the page rather than by each row. */
  storage: StorageUsage | null
  /** `useLocalOnlyRows`, read once by the page. */
  localOnlyRows: ReadonlySet<string> | undefined
  recordAvailable: boolean
  /** Opens the recorder, filing the recording under this tune. */
  onRecord: () => void
  /** Opens the tune form at its lyrics, where they are written. */
  onAddLyrics: () => void
  onReadLyrics: () => void
  /** True while the reader is open, which the lyrics tile zooms into. */
  lyricsOpen: boolean
  /** The name the lyrics tile and the reader share, where the reader zooms. */
  lyricsZoom: string | undefined
  onAddToList: () => void
}) {
  const lyrics = view.tune.lyrics
  const opening = useMemo(() => lyricOpening(lyrics, LYRICS_TILE_LINES), [lyrics])
  const addItems = media.addItems.map((item) =>
    item.label === RECORD && !recordAvailable ? { ...item, disabled: RECORD_UNAVAILABLE } : item,
  )
  // Recordings the plan plays none of fold into one line; opening it lasts for this visit only.
  const heldBack = useRecordingHeldBack()
  const folded =
    media.recordingRows.length > 0 &&
    media.recordingRows.every((row) => heldBack(row.view.recording.id))
  const [unfolded, setUnfolded] = useState(false)
  // A row's play starts this tune's queue at the row's item.
  const startTuneQueue = useStartTune(tuneId)
  const instruments = screen.instruments ?? NO_INSTRUMENTS
  const recordingRows = folded && !unfolded ? [] : media.recordingRows
  const sections = tunePageSections({
    view,
    hasMedia: !media.empty,
    hasScans: scans.has,
  })
  const scansError = <ErrorLine error={scans.error} place="inline" />
  // Each tune has a page of its own, so another tune replacing this one ends the tip with it.
  // Touch only: a pointer shows each row's actions on hover.
  const touch = useStampedDensity() === 'touch'
  const rowKeys = [
    ...recordingRows.map((row) => row.view.recording.id),
    ...media.linkRows.map((row) => row.link.id),
  ]
  const rowTip = useTip('recording_actions', { ready: shown && touch && rowKeys.length > 0 })
  const lastRowKey = rowKeys.at(-1)

  const mediaError = <ErrorLine error={media.error} place="inline" />
  // The start card stands alone, with no heading, as the one way to add while there is nothing.
  const startCard = sections.includes('startCard')
  // Closing Link Recording may leave the control that opened it gone, so focus goes to the start
  // card's Link Recording… while the card shows, a new element when an undo draws it again, and
  // otherwise to this section's add button.
  const addButton = useRef<HTMLButtonElement>(null)
  const linkRecordingButton = useRef<HTMLButtonElement>(null)
  useFocusAfterOverlay(
    () => (startCard ? linkRecordingButton : addButton).current,
    media.focusAfterLinking,
    media.focusedAfterLinking,
    startCard,
  )
  const recordingsSection = startCard ? (
    <div>
      <FirstRecordingCard
        recordAvailable={recordAvailable}
        find={media.find}
        onRecord={onRecord}
        onLinkRecording={() => media.setLinking(true)}
        onPaste={() => media.setPasting(true)}
        takesFocus={media.startCardTakesFocus}
        onFocused={media.startCardFocused}
        linkRecordingRef={linkRecordingButton}
      />
      {mediaError}
    </div>
  ) : (
    <PageSection
      title={RECORDINGS_SECTION}
      add={
        <Menu
          label={ADD_RECORDING}
          trigger={<IconButton ref={addButton} icon={Plus} label={ADD_RECORDING} />}
          items={menuEntries(addItems)}
        />
      }
    >
      {folded && (
        <RecordingsLine
          count={media.recordingRows.length}
          expanded={unfolded}
          onToggle={() => setUnfolded((open) => !open)}
        />
      )}
      {recordingRows.length + media.linkRows.length > 0 && (
        <TuneQueueStartContext value={startTuneQueue}>
          <MediaList label={RECORDINGS_SECTION} boxed>
            {recordingRows.map((row) => (
              <RecordingRow
                key={row.view.recording.id}
                row={row}
                instruments={instruments}
                onRetry={(kind) => media.retry(row.view, kind)}
                storage={storage}
                localOnlyRows={localOnlyRows}
              />
            ))}
            {media.linkRows.map((row) => (
              <LinkRow key={row.link.id} row={row} instruments={instruments} />
            ))}
            {/* Only the page on screen draws the card, never one held or reading behind it. */}
            {shown &&
              rowTip.present &&
              tipRowListNote({
                name: 'recording_actions',
                tip: rowTip,
                returnFocusRowKey: lastRowKey,
              })}
          </MediaList>
        </TuneQueueStartContext>
      )}
      {mediaError}
    </PageSection>
  )

  const addLyrics = sections.includes('addLyrics')
  const addScan = sections.includes('addScan')
  const lyricsTile = useRef<HTMLButtonElement>(null)
  const scansSection = useRef<HTMLElement>(null)
  const addLyricsButton = useRef<HTMLButtonElement>(null)
  const addScanButton = useRef<HTMLButtonElement>(null)
  const lyricsFocus = useFocusWhenReplaced(() => lyricsTile.current, sections.join())
  // The scan just added, which an add puts last, or Add Scans while no scan has drawn.
  const scansFocus = useFocusWhenReplaced(() => {
    const section = scansSection.current
    return (
      section?.querySelector<HTMLElement>('[data-scan-id]:last-child button') ??
      section?.querySelector<HTMLElement>(`button[aria-label="${ADD_SCANS}"]`)
    )
  }, sections.join())
  const growing: { key: string; part: ReactNode }[] = sections.flatMap((section) => {
    if (section === 'lyrics') {
      return [
        {
          key: 'lyrics',
          part: (
            <PageSection title={LYRICS_SECTION} chevron>
              <PressableRow
                ref={lyricsTile}
                variant="plain"
                aria-label={OPEN_LYRICS}
                className="border-default relative block w-full border px-4 py-3 text-start"
                onPress={onReadLyrics}
              >
                <ZoomOrigin name={lyricsZoom} away={lyricsOpen} />
                {opening.map((line, at) => (
                  <span key={at} className="t-body text-primary block">
                    {line}
                  </span>
                ))}
              </PressableRow>
            </PageSection>
          ),
        },
      ]
    }
    if (section === 'scans') {
      return [
        {
          key: 'scans',
          part: (
            <PageSection ref={scansSection} title={SCANS_SECTION} add={scans.controls}>
              {scans.content}
              {scansError}
            </PageSection>
          ),
        },
      ]
    }
    // Both add buttons share one row, so the first of them places it.
    if (section === 'addLyrics' || (section === 'addScan' && !addLyrics)) {
      return [
        {
          key: 'add',
          part: (
            <>
              <AddButtonRow
                buttons={[
                  addLyrics && {
                    key: 'lyrics',
                    button: (
                      <Button
                        ref={addLyricsButton}
                        variant="add"
                        icon={Plus}
                        label={ADD_LYRICS}
                        fullWidth
                        onPress={() => {
                          lyricsFocus.arm(addLyricsButton.current)
                          onAddLyrics()
                        }}
                      />
                    ),
                  },
                  addScan && {
                    key: 'scan',
                    button: (
                      <Button
                        ref={addScanButton}
                        variant="add"
                        icon={Plus}
                        label={ADD_SCAN}
                        shownLabel={scans.adding ? ADDING_SCAN : undefined}
                        aria-disabled={scans.adding || undefined}
                        fullWidth
                        onPress={() => {
                          scansFocus.arm(addScanButton.current)
                          return scans.add()
                        }}
                      />
                    ),
                  },
                ]}
              />
              {/* Mounted empty with the buttons, so screen readers hear the text when it arrives. */}
              <p role="status" className="sr-only">
                {scans.adding && !scans.has ? ADDING_SCAN : ''}
              </p>
            </>
          ),
        },
      ]
    }
    return []
  })

  return (
    <>
      {/* The first recording or link cross-fades the start card into the Recordings box. */}
      <AnimatePresence initial={false} mode="popLayout">
        <motion.div
          key={startCard ? 'startCard' : 'recordings'}
          initial={{ opacity: 0 }}
          animate={{ opacity: 1 }}
          exit={{ opacity: 0 }}
          transition={{ duration: DURATION.base, ease: EASE }}
        >
          {recordingsSection}
        </motion.div>
      </AnimatePresence>
      <GrowingList>
        {growing.map(({ key, part }) => (
          // Spaced inside the part, so its space opens and closes with it.
          <div key={key} className="pt-8">
            {part}
          </div>
        ))}
      </GrowingList>
      {/* A first add that failed leaves no Scans and Images section to say so. */}
      {!scans.has && scansError}
      {sections.map((section) => {
        switch (section) {
          case 'notes':
            return (
              <PageSection key="notes" title={NOTES_SECTION}>
                <TuneNotesField tuneId={tuneId} notes={screen.notes} />
              </PageSection>
            )
          case 'details':
            // Until the instruments are read, a tuning's row could show a name that then changes.
            return (
              screen.instruments && (
                <TuneDetails key="details" view={view} instruments={screen.instruments} />
              )
            )
          case 'lists':
            return screen.inLists.length > 0 ? (
              <PageSection key="lists" title={LISTS_GROUP}>
                <TuneLists inLists={screen.inLists} onAddToList={onAddToList} />
              </PageSection>
            ) : (
              <div key="lists" className="pt-8">
                <TuneLists inLists={[]} onAddToList={onAddToList} />
              </div>
            )
          case 'date':
            return (
              // A hairline, unlike between sections, so the date reads as the tune's, not the lists'.
              <DateAddedLine
                key="date"
                at={view.tune.created_at}
                className="border-default mt-8 border-t pt-3"
              />
            )
          default:
            // Recordings and the parts that grow are placed above.
            return null
        }
      })}
    </>
  )
}
