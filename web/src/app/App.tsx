import { useMemo, type ReactNode } from 'react'
import { RouterProvider } from 'react-router/dom'
import type { PlaybackEngine } from '../features/player/playbackEngine'
import {
  PlaybackEngineContext,
  PlaybackEngineProvider,
} from '../features/player/PlaybackEngineProvider'
import { PlaybackQueueProvider } from '../features/player/PlaybackQueueProvider'
import { PlayerProvider } from '../features/player/PlayerProvider'
import { PlayerContext, type Player } from '../features/player/usePlayer'
import { RecordStateProvider, useRecordState } from '../features/capture/RecordState'
import { PracticeHoldsProvider } from '../features/practice/PracticeHoldsProvider'
import { useAppearance } from '../theme/appearance'
import { ShortcutSheet } from '../features/keyboard/ShortcutSheet'
import { ShortcutSheetProvider } from '../features/keyboard/ShortcutsProvider'
import type { ShortcutSheetLauncher } from '../features/keyboard/shortcutSheetLauncher'
import { ListNameLauncherProvider } from '../features/lists/ListNameSheet'
import { useDensity } from '../platform/density'
import { QuickFind, QuickFindProvider } from '../features/quickFind/QuickFind'
import { AppMotion } from '../theme/motion'
import { RecordLauncherContext, type RecordLauncher as Launcher } from './recordLauncher'
import { useSchemeSync } from '../theme/scheme'
import { TuneFormLauncherProvider, type TuneFormLauncher } from '../features/tune/formLauncher'
import { TuneFormProvider } from '../features/tune/TuneFormProvider'
import { ConfirmProvider } from '../ui/Confirm'
import { PremiumSheetProvider } from '../features/plan/PremiumSheetProvider'
import { useRecordingLimitGate } from '../features/plan/useRecordingLimitGate'
import { StoreProvider } from '../billing/StoreProvider'
import type { Store } from '../billing/store'
import { PlayingRecordingsProvider } from '../billing/PlayingRecordingsProvider'
import { ToastProvider } from '../ui/Toast'
import type { BackAdapter } from '../platform/backHandler'
import { BackStackProvider } from './BackStackProvider'
import { ScreenCommandsProvider } from './screenCommands'
import type { AppRouter } from './router'
import { AppRouterContext } from '../layout/appRouterContext'
import { keepRecordingsView } from '../layout/recordingsView'

/** The app's root. The sole caller of `useDensity`, so every leaf reads it stamped. */
export function App({
  router,
  tuneFormLauncher,
  player,
  playbackEngine,
  backAdapter,
  shortcutSheet,
  store,
}: {
  router: AppRouter
  /** Replaces the tune form, for a test that watches what opens it. */
  tuneFormLauncher?: TuneFormLauncher
  /** Replaces the player, for a test that watches what plays. */
  player?: Player
  /** Replaces the playback engine, for a test that drives what plays. */
  playbackEngine?: PlaybackEngine
  /** The device's back, such as Android's; the web's by default. */
  backAdapter?: BackAdapter
  /** Replaces the shortcut sheet, for a test that watches what opens it. */
  shortcutSheet?: ShortcutSheetLauncher
  /** Replaces the web store; null means purchasing is unavailable. */
  store?: Store | null
}) {
  useDensity()
  useSchemeSync(useAppearance())
  const withSheets = (
    <ShortcutSheetProvider launcher={shortcutSheet}>
      <QuickFindProvider>
        <ScreenCommandsProvider>
          <ListNameLauncherProvider>
            <AppRouterContext value={router}>
              <RouterProvider router={router} />
            </AppRouterContext>
            <ShortcutSheet />
            <QuickFind
              navigate={(to, state) => {
                const { search } = router.state.location
                void router.navigate(keepRecordingsView(to, search), { state })
              }}
            />
          </ListNameLauncherProvider>
        </ScreenCommandsProvider>
      </QuickFindProvider>
    </ShortcutSheetProvider>
  )
  const routed = tuneFormLauncher ? (
    <TuneFormLauncherProvider value={tuneFormLauncher}>{withSheets}</TuneFormLauncherProvider>
  ) : (
    <TuneFormProvider>{withSheets}</TuneFormProvider>
  )
  // Above the router, so practice's holds reach the bar and the recording page in every route,
  // and the round Record button, the capsule, and a tune page reach the one recorder.
  const practiced = (
    <PracticeHoldsProvider>
      <RecordStateProvider>
        <RecordLauncher>{routed}</RecordLauncher>
      </RecordStateProvider>
    </PracticeHoldsProvider>
  )
  // Above the router too, so the bars and practice reach the list that plays.
  const listed = <PlaybackQueueProvider>{practiced}</PlaybackQueueProvider>
  const played = player ? (
    <PlayerContext.Provider value={player}>{listed}</PlayerContext.Provider>
  ) : (
    <PlayerProvider>{listed}</PlayerProvider>
  )
  return (
    <BackStackProvider adapter={backAdapter}>
      <AppMotion>
        <ConfirmProvider>
          <ToastProvider>
            <StoreProvider store={store}>
              {/* Above the Plan sheet too, which says how many recordings play. */}
              <PlayingRecordingsProvider>
                <PremiumSheetProvider>
                  {/* Outside the router, so a loaded item keeps playing across every navigation.
                      The player reaches the engine to prime it inside a play tap. */}
                  {playbackEngine ? (
                    <PlaybackEngineContext.Provider value={playbackEngine}>
                      {played}
                    </PlaybackEngineContext.Provider>
                  ) : (
                    <PlaybackEngineProvider>{played}</PlaybackEngineProvider>
                  )}
                </PremiumSheetProvider>
              </PlayingRecordingsProvider>
            </StoreProvider>
          </ToastProvider>
        </ConfirmProvider>
      </AppMotion>
    </BackStackProvider>
  )
}

/**
 * Hands the recorder's start to the shell's Record controls and the tune page. With no
 * room for another recording the controls stay in place and answer with the Plan sheet instead.
 */
function RecordLauncher({ children }: { children: ReactNode }) {
  const { start } = useRecordState()
  const refuseAtLimit = useRecordingLimitGate()
  const launcher = useMemo<Launcher>(
    () => ({
      start: (options) => {
        if (!refuseAtLimit('record')) start(options)
      },
      available: true,
    }),
    [refuseAtLimit, start],
  )
  return (
    <RecordLauncherContext.Provider value={launcher}>{children}</RecordLauncherContext.Provider>
  )
}
