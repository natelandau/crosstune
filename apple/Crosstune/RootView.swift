import CrosstuneAuth
import CrosstuneUI
import SwiftUI

/// Shows the walkthrough or the signed-out page until someone signs in
/// or starts without an account, then the app on their catalog. An account
/// deleted while signed in shows its account-deleted screen instead, until the
/// person deletes what it left or closes it, or someone signs in.
struct RootView: View {
    let session: AccountSession
    let player: PlayerModel
    let playbackQueue: PlaybackQueue
    let stage: EmbedStage
    let recorders: RecorderHost
    let tuner: TunerModel
    let walkthroughHistory: WalkthroughHistory

    @Environment(\.undoManager) private var undoManager

    @ViewBuilder private var signedOut: some View {
        if let deletedUserID = session.accountDeletedScreenUserID {
            AccountDeletedScreen(
                session: session, userID: deletedUserID, onClose: { session.closeAccountDeletedScreen() },
                isSheet: false
            )
            .id(deletedUserID)
        } else {
            switch SignedOutScreen(
                walkthroughSeen: walkthroughHistory.seen, signedOutThisLaunch: session.signedOutThisLaunch)
            {
            case .walkthrough:
                WalkthroughView(history: walkthroughHistory)
            case .page(let reason):
                SignedOutView(reason: reason)
            }
        }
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
                        // The view between two stores is not always drawn.
                        .id(session.accountChangeCount)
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
        .environment(playbackQueue)
        .onChange(of: session.clerkUserID, initial: true) {
            session.clerkUserChanged()
        }
        .onChange(of: session.clerkTestAccount) {
            session.clerkTestAccountChanged()
        }
        .onChange(of: session.phase, initial: true) {
            session.phaseChanged()
            walkthroughHistory.sessionPhaseChanged(session.phase)
        }
        // What played, and what the Edit menu could undo, belong to the catalog they came from.
        .onChange(of: session.store?.userID) { old, _ in
            // Only a store being left has anything to drop; the first one opening has nothing.
            if old != nil {
                playbackQueue.end(.closed)
                player.leaveStore()
            }
            undoManager?.removeAllActions()
        }
        .onAppear {
            session.settleBeforeLeaving = { [player] in await player.finishSettings() }
        }
        // At launch, beside whoever is signed in, so a kept account deleted elsewhere is marked
        // before the signed-out page next shows.
        .task { await session.checkKeptAccounts() }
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
