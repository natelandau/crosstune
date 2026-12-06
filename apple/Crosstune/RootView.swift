import CrosstuneAuth
import CrosstuneUI
import SwiftUI

/// Shows the walkthrough or the signed-out page, or the welcome screen on the Mac, until someone signs in or starts
/// without an account, then the app on their catalog.
struct RootView: View {
    let session: AccountSession
    let player: PlayerModel
    let listPlayback: ListPlayback
    let stage: EmbedStage
    let recorders: RecorderHost
    let tuner: TunerModel
    #if os(iOS)
        let walkthroughHistory: WalkthroughHistory
    #endif

    @Environment(\.undoManager) private var undoManager

    @ViewBuilder private var signedOut: some View {
        #if os(iOS)
            switch SignedOutScreen(
                walkthroughSeen: walkthroughHistory.seen, signedOutThisLaunch: session.signedOutThisLaunch,
                accountDeleted: session.showsDeletedNotice)
            {
            case .walkthrough:
                WalkthroughView(history: walkthroughHistory)
            case .page(let reason):
                SignedOutView(reason: reason)
            }
        #else
            WelcomeView(notice: session.showsDeletedNotice ? DeletedNotice.text : nil)
        #endif
    }

    var body: some View {
        Group {
            switch session.phase {
            case .loading:
                ProgressView()
            case .signedOut:
                signedOut
            case .signedIn, .device:
                if session.deviceSignIn?.isBeforeChoice == true {
                    DeviceSignInView(session: session)
                } else if let store = session.store {
                    AppShell(store: store, player: player, stage: stage, recorders: recorders, tuner: tuner)
                        .environment(session.syncEngine)
                } else if session.storeFailure == .updateRequired {
                    UpdateRequiredView()
                } else if case .couldNotOpen(let failure) = session.storeFailure {
                    StoreFailureView(session: session, failure: failure)
                } else {
                    // Loading is silence, but the view must exist: an empty body drops the
                    // modifiers below, and with them the phase change that opens the store.
                    Color.clear
                }
            }
        }
        .environment(session)
        .environment(listPlayback)
        .onChange(of: session.clerkUserID, initial: true) {
            session.clerkUserChanged()
        }
        .onChange(of: session.phase, initial: true) {
            session.phaseChanged()
            #if os(iOS)
                walkthroughHistory.sessionPhaseChanged(session.phase)
            #endif
        }
        // What played, and what the Edit menu could undo, belong to the catalog they came from.
        .onChange(of: session.store?.userID) { old, _ in
            // Only a store being left has anything to drop; the first one opening has nothing.
            if old != nil {
                listPlayback.end()
                player.leaveStore()
            }
            undoManager?.removeAllActions()
        }
        .onAppear {
            session.settleBeforeLeaving = { [player] in await player.finishSettings() }
        }
    }
}

/// The signed-in user's catalog did not open. The account stays reachable, so they can sign
/// out and start over.
private struct StoreFailureView: View {
    let session: AccountSession
    let failure: String

    @State private var showsAccount = false

    var body: some View {
        ContentUnavailableView {
            Label("Your tunes did not open", systemImage: "exclamationmark.triangle")
        } description: {
            Text(failure)
                .textSelection(.enabled)
        } actions: {
            Button(AccountSections.title) { showsAccount = true }
        }
        .sheet(isPresented: $showsAccount) {
            AccountView(session: session)
        }
    }
}
