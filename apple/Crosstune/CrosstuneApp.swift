import CrosstuneAnalytics
import CrosstuneAudio
import CrosstuneAuth
import CrosstuneBilling
import CrosstuneDesign
import CrosstuneDiagnostics
import CrosstuneExport
import CrosstuneRecording
import CrosstuneUI
import SwiftUI

#if os(iOS)
    import AppIntents
    import CrosstuneRecordingActivity
    import CrosstuneWidgetIntents
#endif

@main
struct CrosstuneApp: App {
    #if os(macOS)
        @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    #else
        @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    #endif
    @State private var session: AccountSession
    @State private var player: PlayerModel
    /// The Apple Music access read under way, cancelled when a newer one starts.
    @State private var appleMusicRead: Task<Void, Never>?
    @State private var playbackQueue: CrosstuneUI.PlaybackQueue
    @State private var stage = EmbedStage()
    @State private var recorders: RecorderHost
    /// One for the app, so two windows on the Tuner share one microphone session.
    @State private var tuner: TunerModel
    @State private var locationAccess = LocationAccess()
    /// The location editor's reader of where the device is, one for the app.
    @State private var deviceLocation = DeviceLocationProvider()
    /// The open store's plan, made again for each store so another account starts unknown.
    @State private var plan: PlanModel?
    @State private var reviewPrompt: ReviewPrompt
    /// Which window shows the update prompt.
    @State private var updatePromptClaim = UpdatePromptClaim()
    @State private var walkthroughHistory: WalkthroughHistory
    private let analytics: AnalyticsClient
    private let diagnostics: DiagnosticsClient
    /// Nil in a build with no RevenueCat key, which offers no purchase.
    private let purchases: (any PurchaseClient)?
    private let stripePortalURL: URL?
    private let googleClientID: String?
    private let appStoreURL: URL?
    private let testFlightURL: URL?
    #if os(iOS)
        @State private var shareHost: ShareHost
        @State private var appLock: AppLock
        private let widgets: WidgetSession
    #endif
    @Environment(\.scenePhase) private var scenePhase
    /// One for the open store, however many windows show it, so each place is looked up once.
    @State private var placeNamer: Task<Void, Never>?

    init() {
        // Read apart from `AppConfiguration`, so a configuration error that traps is reported.
        let diagnostics = Diagnostics.start(dsn: Bundle.main.object(forInfoDictionaryKey: "SentryDSN") as? String)
        self.diagnostics = diagnostics
        let configuration = AppConfiguration.main
        let reviewPrompt = ReviewPrompt()
        let recorders = RecorderHost(makeLocation: { DeviceLocationProvider() })
        _recorders = State(initialValue: recorders)
        _tuner = State(initialValue: TunerModel(input: TunerInput(), recorders: recorders))
        // Before the first RootView body reads `seen`, so an updated device in use skips the
        // walkthrough.
        let walkthroughHistory = WalkthroughHistory()
        walkthroughHistory.adoptDeviceInUse(RememberedUser())
        _walkthroughHistory = State(initialValue: walkthroughHistory)
        #if os(iOS)
            let activityController = RecordingActivityController(client: LiveRecordingActivityClient())
            activityController.launch()
            // Keeps the recording Live Activity in step with the recorder for the app's lifetime.
            Task { await activityController.run(host: recorders) }
        #endif
        _reviewPrompt = State(initialValue: reviewPrompt)
        // With a stored choice, the SDK is set up now (or never, when sharing is off). With none,
        // setup waits for the region default and the remembered user is applied then.
        let reportingAnalytics =
            (configuration.postHogHost.map { Analytics.start(token: configuration.postHogToken, host: $0) }
            ?? .noop)
            .observing(reviewPrompt.observer)
        #if os(iOS)
            // Before the first event and the first view, so tips learn of every action.
            AppTips.configure()
            let analytics = reportingAnalytics.observing(TipEvents.observer)
        #else
            let analytics = reportingAnalytics
        #endif
        let apiOrigin = configuration.apiOrigin
        DeviceBackgroundUploads.launch(apiOrigin: apiOrigin)
        UsageData.launch(analytics, region: { try await Region.fetch(origin: apiOrigin) })
        self.analytics = analytics
        let purchases: (any PurchaseClient)? = configuration.revenueCatAPIKey.map {
            RevenueCatPurchases(apiKey: $0, diagnostics: diagnostics)
        }
        self.purchases = purchases
        stripePortalURL = configuration.stripePortalURL
        googleClientID = configuration.googleClientID
        appStoreURL = UpdatePromptText.appStoreURL(id: configuration.appStoreID)
        testFlightURL = UpdatePromptText.testFlightURL(id: configuration.appStoreID)
        // Before any window can start an export, so only files a past run left behind go.
        ExportWorkFolder.removeLeftovers()
        // A private response can reach the shared URL cache outside the API's own session, so
        // each launch starts with it empty.
        URLCache.shared.removeAllCachedResponses()
        let player = PlayerModel.device(analytics: analytics, diagnostics: diagnostics)
        _player = State(initialValue: player)
        let playbackQueue = CrosstuneUI.PlaybackQueue.device(player: player, analytics: analytics)
        _playbackQueue = State(initialValue: playbackQueue)
        let session = AccountSession(
            publishableKey: configuration.clerkPublishableKey,
            apiOrigin: configuration.apiOrigin,
            clientVersion: configuration.clientVersion,
            storageOrigin: configuration.storageOrigin,
            analytics: analytics,
            diagnostics: diagnostics,
            deviceSettings: { DeviceSettings.current() },
            assistiveTech: { AssistiveTech.current() },
            holdBackgroundTime: DeviceBackgroundTime.holder,
            // A capture a crash or kill cut short is saved now rather than waiting on the user.
            storeOpened: { await Recorder.recoverLeftoverCaptures(in: $0) }
        )
        _session = State(initialValue: session)
        session.identifyPurchases = { [purchases] userID in await purchases?.identify(userID: userID) }
        session.restorePurchases = { [purchases] in
            guard let purchases else { return false }
            return await purchases.restore() != .failed
        }
        session.signOutOfPurchases = { [purchases] in await purchases?.signedOut() }
        #if os(iOS)
            // An alert's default button fills with the alert's UIKit tint, which would otherwise be
            // the AccentColor asset: too light under white text in dark mode.
            UIView.appearance(whenContainedInInstancesOf: [UIAlertController.self]).tintColor =
                UIColor(Palette.accentFill)
            let shareHost = ShareHost.appGroup(
                resolve: LinkSheetModel.lookUpOnDevice, analytics: analytics,
                diagnostics: diagnostics)
            let appLock = Self.makeAppLock()
            appLock.followsForeground()
            _appLock = State(initialValue: appLock)
            let widgets = WidgetSession.appGroup()
            self.widgets = widgets
            // Before the first scene, because a widget or Live Activity button can launch the app.
            let controls = widgets.controls(playbackQueue: playbackQueue, recorders: recorders)
            AppDependencyManager.shared.add(dependency: controls as any RecordingControl)
            AppDependencyManager.shared.add(dependency: controls as any WidgetPlaybackControl)
            session.userLeft = { [shareHost, widgets, weak session] userID, consent in
                shareHost.userLeft(userID, consent: consent)
                // The pages are not kept per user, so they can be the next user's by now.
                if session?.isAnotherUserSignedIn(than: userID) != true { widgets.userLeft() }
            }
            session.keptDataRemoved = { [shareHost] userID in shareHost.userLeft(userID, consent: .personConfirmed) }
            session.sharedItemsNotYetAdded = shareHost.itemsNotYetAdded
            session.moveDeviceSharedItems = { [shareHost] userID in await shareHost.moveDeviceItems(into: userID) }
            _shareHost = State(initialValue: shareHost)
        #endif
    }

    var body: some Scene {
        let mainWindow = WindowContent {
            content
                .environment(\.analytics, analytics)
                .environment(\.diagnostics, diagnostics)
                .environment(\.plan, plan)
                .environment(\.reviewPrompt, reviewPrompt)
                .environment(\.updatePromptClaim, updatePromptClaim)
                .environment(\.purchases, purchases)
                .environment(\.stripePortalURL, stripePortalURL)
                .environment(\.googleClientID, googleClientID)
                .environment(\.appStoreURL, appStoreURL)
                .environment(\.testFlightURL, testFlightURL)
                .environment(\.placeSearch, MapKitPlaceSearch.self)
                .environment(\.nearbySearch, MapKitNearbySearch.self)
                .environment(\.locationAccess, locationAccess)
                .environment(\.locationProvider, deviceLocation)
                #if os(iOS)
                    .environment(shareHost)
                    .environment(appLock)
                    .appLockCover(appLock)
                #endif
                .followsDisplaySettings()
                .keyboardDismissal()
                .tint(appTint)
        }
        // SwiftUI can call this closure on its drawing thread while the window animates, where a
        // main actor closure stops the app. So it only returns a view, and reads nothing.
        WindowGroup(id: AppCommands.mainWindow) { @Sendable in
            mainWindow
        }
        .commands {
            SidebarCommands()
            AppCommands()
        }
        .onChange(of: scenePhase, initial: true) {
            switch scenePhase {
            case .active: diagnostics.note(.sceneActive)
            case .inactive: diagnostics.note(.sceneInactive)
            case .background: diagnostics.note(.sceneBackground)
            @unknown default: break
            }
            session.sceneActivityChanged(isActive: scenePhase == .active)
            if scenePhase == .background {
                player.leftForeground()
                reviewPrompt.leftForeground()
            }
            if scenePhase == .active {
                // A grant may have ended while the app was away.
                plan?.judgeAgain()
                reviewPrompt.opened()
                #if os(iOS)
                    Task { await shareHost.becameActive() }
                #endif
            }
        }
        // Play first reads whether Apple Music songs play in full; a subscription or a grant can
        // change while the app is away or offline. Read here, not in a window, so several Mac
        // windows read once.
        .onChange(of: AppleMusicRead(isActive: scenePhase == .active, hasNetwork: session.hasNetwork), initial: true) {
            _, read in
            appleMusicRead?.cancel()
            guard read.isActive else { return }
            appleMusicRead = Task { await player.readAppleMusicAccess(online: read.hasNetwork) }
        }
        .onChange(of: session.store.map(ObjectIdentifier.init), initial: true) {
            if let store = session.store {
                playbackQueue.attach(to: store, online: { [session] in session.hasNetwork })
            } else {
                playbackQueue.detach()
            }
        }
        .onChange(of: session.store?.userID, initial: true) { oldUserID, _ in
            let plan = StorePlan.bind(
                session.store, player: player, purchases: purchases, diagnostics: diagnostics)
            self.plan = plan
            placeNamer?.cancel()
            placeNamer = session.store.map { store in Task { await RecordingPlaceNamer(store: store).run() } }
            #if os(iOS)
                shareHost.storeChanged(session.store)
                widgets.storeChanged(
                    from: oldUserID, to: session.store, shareHost: shareHost, recorders: recorders,
                    playbackQueue: playbackQueue, plan: plan)
            #endif
        }
        #if os(iOS)
            .onChange(of: session.phase, initial: true) {
                if case .signedIn(let userID, confirmed: true) = session.phase { shareHost.signInConfirmed(userID) }
            }
        #endif

        #if os(macOS)
            Settings {
                settings
                    .environment(\.analytics, analytics)
                    .environment(\.diagnostics, diagnostics)
                    .environment(\.plan, plan)
                    .environment(\.purchases, purchases)
                    .environment(\.stripePortalURL, stripePortalURL)
                    .environment(\.googleClientID, googleClientID)
                    .environment(\.store, session.store)
                    .environment(\.locationAccess, locationAccess)
                    .environment(session.syncEngine)
                    .environment(session)
                    .environment(player)
                    .followsDisplaySettings()
                    .tint(appTint)
            }
        #endif
    }

    #if os(iOS)
        private static func makeAppLock() -> AppLock {
            #if DEBUG
                // Sample and marketing launches keep a lock of their own. No prompt guards it, unless
                // `-SampleOwnerCheck` asks for the device's own, to check the lock over sample data.
                if CommandLine.arguments.contains("-SampleShell") || CommandLine.arguments.contains("-MarketingShell") {
                    let defaults = UserDefaults(suiteName: "app.crosstune.sample") ?? .standard
                    guard !CommandLine.arguments.contains("-SampleOwnerCheck") else {
                        return AppLock(
                            defaults: defaults, unlockReason: AppLockText.unlockReason,
                            changeReason: AppLockText.changeReason)
                    }
                    return AppLock(
                        defaults: defaults, check: FixedDeviceOwnerCheck(answer: true), method: { .faceID },
                        unlockReason: AppLockText.unlockReason, changeReason: AppLockText.changeReason)
                }
            #endif
            return AppLock(unlockReason: AppLockText.unlockReason, changeReason: AppLockText.changeReason)
        }
    #endif

    private var appTint: Color { Palette.textPrimary }

    #if os(macOS)
        @ViewBuilder private var settings: some View {
            #if DEBUG
                if CommandLine.arguments.contains("-SampleShell") {
                    SampleSettings(plan: SamplePlan.fromArguments(), screen: SampleScreen.fromArguments())
                } else {
                    MacSettingsTabs()
                }
            #else
                MacSettingsTabs()
            #endif
        }
    #endif

    @ViewBuilder private var content: some View {
        #if DEBUG
            // Shows the shell over the marketing site's fixture, named by the argument after the flag.
            if let flag = CommandLine.arguments.firstIndex(of: "-MarketingShell"),
                CommandLine.arguments.indices.contains(flag + 1)
            {
                MarketingShell(fixture: URL(filePath: CommandLine.arguments[flag + 1]))
            } else if CommandLine.arguments.contains("-SampleShell") {
                // Shows the shell over sample data without signing in, for screenshots, opened on the
                // surface `-SampleScreen` names.
                SampleShell(
                    playing: CommandLine.arguments.contains("-SamplePlaying"),
                    playingRecording: CommandLine.arguments.contains("-SamplePlayingRecording"),
                    plan: SamplePlan.fromArguments(), screen: SampleScreen.fromArguments()
                )
                #if os(iOS)
                    // Settings shows the account group only with a session, as the Mac's Settings
                    // window has; any other sample screen keeps none, so nothing shows an account.
                    .environment(SampleScreen.fromArguments() == .deleteAccount ? session : nil)
                #endif
            } else {
                root
            }
        #else
            root
        #endif
    }

    private var root: some View {
        RootView(
            session: session, player: player, playbackQueue: playbackQueue, stage: stage, recorders: recorders,
            tuner: tuner, walkthroughHistory: walkthroughHistory)
    }
}

/// Builds the main window's content in a view's body, which SwiftUI runs on the main actor.
private struct WindowContent<Content: View>: View {
    @ViewBuilder let content: @MainActor () -> Content

    var body: some View { content() }
}

#if os(iOS)
    struct CrosstuneAppIntents: AppIntentsPackage {
        static var includedPackages: [any AppIntentsPackage.Type] {
            [RecordingActivityIntents.self, WidgetIntents.self]
        }
    }
#endif

#if os(macOS)
    final class AppDelegate: NSObject, NSApplicationDelegate {
        /// A new-tune draft with a title makes its tune before the app quits, as closing its
        /// window does.
        func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
            OpenDrafts.shared.holdsQuit { sender.reply(toApplicationShouldTerminate: true) }
                ? .terminateLater : .terminateNow
        }
    }
#endif

#if os(iOS)
    final class AppDelegate: NSObject, UIApplicationDelegate {
        /// Resumes recording uploads the system finished while the app was not running.
        /// Returns once the uploads are handled, so the system can suspend the app again.
        func application(
            _ application: UIApplication, handleEventsForBackgroundURLSession identifier: String
        ) async {
            await withCheckedContinuation { continuation in
                DeviceBackgroundUploads.handleWake(identifier: identifier) { continuation.resume() }
            }
        }
    }
#endif

/// When the app reads the Apple Music access again: each time it becomes active or the network
/// changes.
private struct AppleMusicRead: Equatable {
    var isActive: Bool
    var hasNetwork: Bool
}
