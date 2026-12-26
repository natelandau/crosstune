import { Ellipsis, Info, Play } from 'lucide-react'
import {
  useContext,
  useEffect,
  useLayoutEffect,
  useRef,
  useState,
  type CSSProperties,
  type ReactNode,
  type RefObject,
} from 'react'
import { createPortal } from 'react-dom'
import { RECORDING_LIMITS } from '../../api/vocabulary'
import { Dialog } from 'react-aria-components'
import { useLocation, useNavigate } from 'react-router'
import { useOnline } from '../../sync/SyncProvider'
import { canSplit } from '../../billing/plan'
import { usePlanOrUnknown } from '../../billing/usePlan'
import { usePlayingRecordings } from '../../billing/usePlayingRecordings'
import { useLeaveTo, useLeaveWhenMissing } from '../../layout/backHistory'
import { destination } from '../../layout/destinations'
import { usePaneHeight } from '../../layout/pane'
import { AppRouterContext, latestLocation } from '../../layout/appRouterContext'
import { PageBack } from '../../layout/PageBack'
import { PaneBar } from '../../layout/PaneBar'
import { tuneHomePath } from '../../layout/tuneHome'
import { useFrame } from '../../platform/frame'
import { useWakeLock } from '../../platform/wakeLock'
import { IconButton } from '../../ui/IconButton'
import { PageSection } from '../../ui/PageSection'
import { KeyTileButton } from '../../ui/KeyTileButton'
import { RenamableTitle } from '../../ui/RenamableTitle'
import { useConfirm } from '../../ui/Confirm'
import { ErrorLine } from '../../ui/ErrorLine'
import { Menu } from '../../ui/Menu'
import { Tabs } from '../../ui/Tabs'
import { MORE_ACTIONS } from '../../ui/menuCopy'
import { isOverlayOpen, useOverlayClaim, useOverlayOpen } from '../../ui/overlayClaim'
import { menuEntries } from '../../ui/sharedActions'
import { useElementSize } from '../../ui/useElementSize'
import { useLatest } from '../../ui/useLatest'
import { useEscapeCapture } from '../../ui/useEscapeCapture'
import { springEasing } from '../../theme/motion'
import { useAnalytics } from '../../usage/AnalyticsProvider'
import type { RecordingPageLayout, Source } from '../../usage/events'
import { isMonoFromRow, isolateFromRow } from '../player/isolate/isolateSetting'
import { RecordingPlanGate } from '../plan/RecordingPlanGate'
import {
  practiceBlock,
  splitDisabledReason,
  trimDisabledReason,
  type PracticeBlock,
} from '../practice/practiceAvailability'
import { usePracticeHolds } from '../practice/practiceHolds'
import { PracticeStartContext } from '../practice/practiceStart'
import { PlaybackEngineContext } from '../player/PlaybackEngineProvider'
import type { PlaybackEngine } from '../player/playbackEngine'
import { useShowsRecordingPage } from '../player/pagePlayback'
import { usePlaybackQueue } from '../player/usePlaybackQueue'
import { useQueuePlaysRecording } from '../player/useQueuePlaysRecording'
import { useRecordingHeldBack } from '../player/useRecordingHeldBack'
import { isPracticing, usePlayer } from '../player/usePlayer'
import { useRecordingEngine } from '../practice/useRecordingEngine'
import { PracticeView, type SavedFocus } from '../practice/PracticeView'
import { SplitPanel } from '../practice/SplitPanel'
import { useHoldShellBars } from '../../layout/shellBars'
import { TrimPanel } from '../practice/TrimPanel'
import { inPractice, type PracticeKeyScope } from '../practice/usePracticeKeys'
import { usePracticeLog } from '../practice/usePracticeLog'
import { useTrimHold } from '../practice/useTrimHold'
import { RecordingExportSheet } from '../recordings/export/RecordingExportSheet'
import { exportMenuItems } from '../recordings/export/useRecordingExport'
import { useRecordingExportSheet } from '../recordings/export/useRecordingExportSheet'
import { useRecordingActionsWith } from '../recordings/useRecordingActionsWith'
import type { RecordingView } from '../recordings/useRecordings'
import { useUploadLimits } from '../recordings/useUploadLimits'
import { RECORDING_NAME_LABEL } from '../recordings/recordingCopy'
import { recordingLabel } from '../recordings/recordingMatch'
import { useUserTune } from '../tune/useUserTune'
import { DETAILS, LISTEN } from './recordingPageCopy'
import { RecordingDetails } from './recordingEditors'
import { entryOf, reportedEntry } from './recordingPageState'
import { useRecordingAttributeWrite } from './useRecordingAttributeWrite'
import { useRecordingPageView, type RecordingPageView } from './useRecordingPageView'

const RECORDINGS = destination('recordings')

// The narrowest page that shows practice and Details in one column; narrower, they are tabs.
const WIDE_MIN_WIDTH = 664

// The spring a snapped loop handle settles with.
const PRACTICE_STYLE = { '--spring': springEasing() } as CSSProperties

// Practice remounts only with its recording, so there is no earlier view's focus to carry.
const NO_SAVED_FOCUS: SavedFocus = { peek: () => null, keep: () => {} }

/**
 * One recording as a page, in the detail of the tab it opened from. On a narrow page it shows
 * Listen and Details as tabs; wider, the player sits under the header, with Details right
 * below it in a readable column. The page belongs to its recording, never to the player: opening it leaves playback alone, and Play
 * loads it. Playback its Play loads is the page's own, with no dock, and stops when the page
 * goes; while it shows the loaded recording, its controls are the only player. Back returns
 * to `parent`, named `parentLabel`, which the page also leaves for once its recording is gone.
 */
export function RecordingPage({
  recordingId,
  parent,
  parentLabel,
}: {
  recordingId: string
  parent: string
  parentLabel: string
}) {
  const location = useLocation()
  const [opening] = useState(() => entryOf(location.state))
  // A Recordings parent carries the view in its search.
  const [parentPath = parent] = parent.split('?')
  const source: Source = opening.source ?? (parentPath === RECORDINGS.root ? 'recordings' : 'tune')
  useShowsRecordingPage(recordingId)
  // Opening the page of the recording a queue already plays ends the queue and stops the
  // playback, as if the person had browsed here with nothing playing. A queue that reaches the
  // recording while its page shows keeps playing it.
  const { end: endQueue } = usePlaybackQueue()
  const queuePlays = useQueuePlaysRecording(recordingId)
  const queuePlaysRef = useLatest(queuePlays)
  useEffect(() => {
    if (queuePlaysRef.current) endQueue('closed')
  }, [recordingId, queuePlaysRef, endQueue])
  const state = useRecordingPageView(recordingId)
  const { view, shows } = state
  const plays = !useRecordingHeldBack()(recordingId)
  const trims = !usePlayingRecordings().holdsBack(recordingId)
  const splits = canSplit(usePlanOrUnknown())

  // The page's own width, not the device's, picks the layout.
  const root = useRef<HTMLDivElement>(null)
  const width = useElementSize(root).width
  // Nothing shows until the width is known, so practice never mounts in a layout it then leaves.
  const measured = width > 0
  const wide = width >= WIDE_MIN_WIDTH
  // Practice's keys reach the whole page, its tabs and header included, but Details under it.
  const details = useRef<HTMLDivElement>(null)
  const [keyScope] = useState<PracticeKeyScope>(() => ({ root, outside: [details] }))
  // Every page opens on Listen, the common case. Nothing carries the tab from one page to the
  // next.
  const [tab, chooseTab] = useState<RecordingPageTab>('practice')
  const editing = shows !== 'main'
  const practiceShown = !editing && (wide || tab === 'practice')
  const practiceShownRef = useLatest(practiceShown)
  // Practice renders into one node that each layout's slot holds, so a tab switch or the fold
  // moves it rather than remounting it, and its zoom and selected loop hold.
  const [practiceHost] = useState(() => {
    const host = document.createElement('div')
    host.className = 'contents'
    return host
  })

  const navigate = useNavigate()
  const router = useContext(AppRouterContext)
  const locationRef = useLatest(location)
  useOpenedReport({
    recordingId,
    source,
    layout: wide ? 'wide' : tab,
    ready: measured && view !== null && opening.reported !== true,
    // The entry keeps who opened it and from where, so Back and reload onto it neither report
    // it again nor reopen the tab this open asked for.
    onReported: () => {
      const { key, pathname, search } = locationRef.current
      const latest = router && latestLocation(router)
      // The page stays on screen for a moment after the musician leaves it, and replacing the
      // entry they left for would bring them back.
      if (latest && latest.key !== key) return
      void navigate(pathname + search, { replace: true, state: reportedEntry(opening) })
    },
  })
  useLeaveWhenMissing(state.missing, parent)

  // An opener that asks for Practice, such as the dock's Expand, hands the page the keyboard,
  // so practice's keys work at once; focus left on the opener would sit outside the page.
  const takesFocus = useRef(opening.tab === 'practice')
  useEffect(() => {
    if (!takesFocus.current || !measured || view === null) return
    takesFocus.current = false
    root.current?.querySelector<HTMLElement>('h1')?.focus({ preventScroll: true })
  }, [measured, view])

  const holds = usePracticeHolds()
  // Practice of a recording the player has not loaded hears nothing, and a list or row play
  // heard as recorded is only a look, so what plays meanwhile stays the dock's own play.
  const player = usePlayer()
  const practicing = isPracticing(player, recordingId)
  usePracticeLog(practiceShown && practicing ? recordingId : null, holds)
  // One engine for Details, practice, and the editors, so a scrub or loop in one holds in the next.
  const recordingEngine = useRecordingEngine(view)
  // A recording practiced with the device propped up with the hands on the violin, must not dim.
  useWakeLock(plays && (practiceShown || editing))

  const leaveTo = useLeaveTo()
  const openTune = (tuneId: string) => {
    if (parentPath.split('/').at(-1) === tuneId) leaveTo(parent)
    else void navigate(tuneHomePath(tuneId))
  }
  const confirm = useConfirm()
  const uploadLimits = useUploadLimits()
  const userTune = useUserTune(view?.tuneId ?? null)
  const online = useOnline()
  const recordingExport = useRecordingExportSheet()
  const actions = useRecordingActionsWith({
    confirm,
    pin: userTune
      ? { userTuneId: userTune.id, recordingId: userTune.play_recording_id ?? null }
      : undefined,
    onTrim: () => state.openEditor('trim'),
    trimBlocked: view
      ? trimDisabledReason(view.recording, view.file, uploadLimits, state.audio, splits)
      : undefined,
    onSplit: () => state.openEditor('split'),
    splitBlocked: view
      ? splitDisabledReason(view.recording, view.file, uploadLimits, state.audio)
      : undefined,
    onOpenTune: (opened) => {
      if (opened.tuneId) openTune(opened.tuneId)
    },
    exportItems: (exported) => exportMenuItems(exported, online, recordingExport.exportOne),
  })

  // Leaving trim or split puts focus back on More, once whatever it stacked, such as Save's
  // question, has let go of it.
  const moreRef = useRef<HTMLButtonElement>(null)
  const returning = useRef(false)
  const overlayOpen = useOverlayOpen()
  useEffect(() => {
    if (editing) returning.current = true
    else if (returning.current && !overlayOpen) {
      returning.current = false
      moreRef.current?.focus()
    }
  }, [editing, overlayOpen])

  // A plan that stops allowing the edit leaves the editor, so nothing saves a trim or split the
  // plan no longer allows, and a later purchase never reopens it.
  const editAllowed = shows === 'split' ? splits : trims
  const leaveEditorRef = useLatest(state.leaveEditor)
  useEffect(() => {
    if (editing && !editAllowed) leaveEditorRef.current()
  }, [editing, editAllowed, leaveEditorRef])

  const paneHeight = usePaneHeight()
  // The editors and the narrow Listen tab fill the pane. An editor keeps that height; Listen
  // grows past it on a window too short for it, so the whole page scrolls rather than only its
  // controls. Wide, practice takes only its own height, so Details starts under its controls.
  const fills = (editing || (practiceShown && !wide)) && paneHeight > 0
  const fillHeight = `calc(${paneHeight}px - var(--float-clearance))`
  const error = actions.error ?? recordingExport.error ?? state.error
  // Why practice cannot play the recording yet, a plan that does not play it first.
  const blocked = view ? practiceBlock(view.recording, view.file, state.audio, plays) : undefined
  // The body's own layout, which the gate's wrappers pass through.
  const bodyClass = fills ? 'flex min-h-0 flex-1 flex-col' : ''

  return (
    <PracticeStartContext.Provider value={recordingEngine.startPractice}>
      <div
        ref={root}
        className={fills ? 'flex flex-col' : undefined}
        style={fills ? (editing ? { height: fillHeight } : { minHeight: fillHeight }) : undefined}
      >
        {!measured ? null : editing && view ? (
          <Editor state={state} view={view} engine={recordingEngine.engine} />
        ) : (
          <>
            <PageHeader
              recordingId={recordingId}
              view={view}
              plays={plays}
              title={state.title}
              subtitle={state.subtitle}
              onOpenTune={openTune}
              parent={parent}
              parentLabel={parentLabel}
              more={
                <Menu
                  label={MORE_ACTIONS}
                  trigger={
                    <IconButton
                      ref={moreRef}
                      icon={Ellipsis}
                      label={MORE_ACTIONS}
                      isDisabled={!view}
                    />
                  }
                  items={view ? menuEntries(actions.pageMenuFor(view)) : []}
                />
              }
            />
            <RecordingPlanGate
              view={view}
              plays={plays}
              error={error}
              // A page's Plan offers only its own recording's export.
              onAction={() => {
                if (view) recordingExport.downloadOne(view)
              }}
              className={bodyClass}
            >
              {(bodyError) =>
                view && (
                  <>
                    {wide ? (
                      <>
                        <PracticeSlot host={practiceHost} />
                        <div
                          ref={details}
                          className="max-w-page mx-auto w-full shrink-0 px-4 pt-4 pb-12"
                        >
                          <PageSection title={DETAILS}>
                            <RecordingDetails view={view} location={state.location} />
                          </PageSection>
                        </div>
                      </>
                    ) : (
                      <Tabs
                        label={state.title}
                        tabs={[
                          { id: 'practice', label: LISTEN, icon: Play },
                          { id: 'details', label: DETAILS, icon: Info },
                        ]}
                        selected={tab}
                        onChange={chooseTab}
                        container="page"
                        className={bodyClass}
                        panelClassName={(id) =>
                          id === 'details'
                            ? 'flex flex-col gap-6 px-4 pt-4 pb-12'
                            : 'flex min-h-0 flex-1 flex-col'
                        }
                      >
                        {(id) =>
                          id === 'details' ? (
                            <>
                              <ErrorLine error={bodyError} place="inline" />
                              <RecordingDetails view={view} location={state.location} />
                            </>
                          ) : (
                            <PracticeSlot host={practiceHost} />
                          )
                        }
                      </Tabs>
                    )}
                    {createPortal(
                      <PracticeArea
                        state={state}
                        view={view}
                        error={bodyError}
                        engine={recordingEngine}
                        blocked={blocked}
                        keyScope={keyScope}
                        shownRef={practiceShownRef}
                        queuePlays={queuePlays}
                      />,
                      practiceHost,
                    )}
                  </>
                )
              }
            </RecordingPlanGate>
          </>
        )}
        <RecordingExportSheet {...recordingExport.sheet} />
      </div>
    </PracticeStartContext.Provider>
  )
}

/** Where practice shows in the layout the page has now, holding `host`. */
function PracticeSlot({ host }: { host: HTMLElement }) {
  const slot = useRef<HTMLDivElement>(null)
  useLayoutEffect(() => {
    slot.current?.append(host)
    return () => host.remove()
  }, [host])
  return <div ref={slot} className="contents" />
}

type RecordingPageTab = 'details' | 'practice'

/**
 * Back and More in the pane bar, then the recording's tune, which opens it, over the title, which
 * renames the recording, over when it was recorded and how long it plays.
 */
function PageHeader({
  recordingId,
  view,
  plays,
  title,
  subtitle,
  onOpenTune,
  parent,
  parentLabel,
  more,
}: {
  recordingId: string
  /** Null until the row is read and once it is gone. */
  view: RecordingView | null
  /** False while the plan holds the recording back, which blocks every edit. */
  plays: boolean
  title: string
  subtitle: string
  onOpenTune: (tuneId: string) => void
  parent: string
  parentLabel: string
  more: ReactNode
}) {
  // Off the phone More sits on the title's row, as it does on a tune's page.
  const moreOnTitle = useFrame() !== 'phone'
  const rename = useRecordingAttributeWrite(recordingId)
  return (
    <>
      <PaneBar
        leading={<PageBack to={parent} label={parentLabel} />}
        trailing={!moreOnTitle && more}
      />
      <header className="flex flex-col gap-1 px-4 pt-2 pb-4">
        {view?.tuneId && view.tuneTitle && (
          <KeyTileButton
            title={view.tuneTitle}
            keyName={view.tuneKey}
            onPress={() => onOpenTune(view.tuneId!)}
          />
        )}
        <RenamableTitle
          title={title}
          isNamed={view !== null && recordingLabel(view) !== ''}
          fieldLabel={RECORDING_NAME_LABEL}
          maxLength={RECORDING_LIMITS.label}
          editable={view !== null && plays}
          paneFocus
          onRename={(label) => void rename.write({ label })}
          trailing={moreOnTitle && more}
        />
        <p data-recording-subtitle className="t-secondary text-secondary">
          {subtitle}
        </p>
        <ErrorLine error={rename.error} place="inline" />
      </header>
    </>
  )
}

/** The player: Listen, its tools, and loop editing. */
function PracticeArea({
  state,
  view,
  error,
  engine,
  blocked,
  keyScope,
  shownRef,
  queuePlays,
}: {
  state: RecordingPageView
  view: RecordingView
  error: string | null
  engine: ReturnType<typeof useRecordingEngine>
  keyScope: PracticeKeyScope
  /** Whether practice shows now; hidden behind Details it hears no keys. */
  shownRef: RefObject<boolean>
  /** Why practice cannot play the recording yet. */
  blocked: PracticeBlock | undefined
  /** Whether a running queue plays the recording now. */
  queuePlays: boolean
}) {
  // Escape steps out of what practice holds, such as a rename or the selected loop.
  const escapeRef = useRef<(() => boolean) | null>(null)
  const isTop = () => shownRef.current && !isOverlayOpen()
  useStepOutOfPractice(escapeRef, keyScope, isTop)
  return (
    // Clipped sideways: a loop handle's touch target reaches past the waveform's edge, and must
    // not make the pane scroll sideways. The clip also keeps that target on screen, which loses
    // nothing a finger could reach.
    <div
      data-practice
      className="flex min-h-0 flex-1 flex-col gap-3 overflow-x-clip px-4 pt-3 pb-4"
      style={PRACTICE_STYLE}
    >
      <ErrorLine error={error} place="stack" />
      {state.trimNotice && (
        <p role="status" className="t-secondary m-0 text-center">
          {state.trimNotice}
        </p>
      )}
      <PracticeView
        view={view}
        engine={engine.engine}
        loaded={engine.loaded}
        shown={state.peaks}
        blocked={blocked}
        escapeRef={escapeRef}
        savedFocus={NO_SAVED_FOCUS}
        isTop={isTop}
        keyScope={keyScope}
        queuePlays={queuePlays}
        onError={state.setError}
      />
    </div>
  )
}

/** Hands Escape to practice while it is on top, and lets it go on when practice has nothing to
 * step out of. */
function useStepOutOfPractice(
  escapeRef: RefObject<(() => boolean) | null>,
  scope: PracticeKeyScope,
  isTop: () => boolean,
) {
  useEscapeCapture(() => escapeRef.current?.() ?? false, {
    when: (event) => !event.defaultPrevented && isTop() && inPractice(event.target, scope),
  })
}

/**
 * The trim or split view in place of the page, claiming back and Escape as an overlay does, with
 * the tab bar hidden, since it edits the recording itself. It drives the page's own engine, so
 * editing a recording the player has not loaded never touches what plays.
 */
function Editor({
  state,
  view,
  engine,
}: {
  state: RecordingPageView
  view: RecordingView
  engine: PlaybackEngine
}) {
  return (
    <PlaybackEngineContext.Provider value={engine}>
      <EditorPanel state={state} view={view} />
    </PlaybackEngineContext.Provider>
  )
}

function EditorPanel({ state, view }: { state: RecordingPageView; view: RecordingView }) {
  // A device back steps out as Escape does, through whichever editor is showing.
  const stepOutRef = useRef<(() => void) | null>(null)
  const isTop = useOverlayClaim({ coversShell: true, close: () => stepOutRef.current?.() })
  useHoldShellBars('none')
  const { recording } = view
  useTrimHold(recording.id, true, {
    speed: recording.speed_percent,
    pitch: recording.pitch_cents,
    isolate: isolateFromRow(recording),
    isMono: isMonoFromRow(recording),
  })
  const Panel = state.shows === 'trim' ? TrimPanel : SplitPanel
  // A dialog, so the editor takes its name from its header's title as it did over practice.
  return (
    <Dialog
      data-practice
      className="flex min-h-0 flex-1 flex-col pb-4 outline-none"
      style={PRACTICE_STYLE}
    >
      <Panel
        view={view}
        shown={state.peaks}
        isTop={isTop}
        stepOutRef={stepOutRef}
        onDone={state.leaveEditor}
        onTrimmedElsewhere={state.trimmedElsewhere}
      />
    </Dialog>
  )
}

/** Sends `recording_page_opened` once per open, once the layout the page shows is known. */
function useOpenedReport({
  recordingId,
  source,
  layout,
  ready,
  onReported,
}: {
  recordingId: string
  source: Source
  layout: RecordingPageLayout
  ready: boolean
  onReported: () => void
}) {
  const analytics = useAnalytics()
  const sent = useRef(false)
  const onReportedRef = useLatest(onReported)
  useEffect(() => {
    if (sent.current || !ready) return
    sent.current = true
    analytics.send('recording_page_opened', { recording_id: recordingId, layout, source })
    onReportedRef.current()
  }, [analytics, recordingId, layout, source, ready, onReportedRef])
}
