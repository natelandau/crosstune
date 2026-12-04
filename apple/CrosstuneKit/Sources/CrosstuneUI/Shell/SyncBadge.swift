import CrosstuneAuth
import CrosstuneDesign
import CrosstuneSync
import SwiftUI

/// The sync state, shown only when it needs attention: `Update required`, `Offline`, `Sign in
/// again`, or `Sync failed`, as a chip in the state's tone, which a press acts on when it takes
/// an action. A clean or running sync says nothing; Settings holds the full state.
public struct SyncBadge: View {
    private let status: SyncStatus

    /// The status to show, or nil when nothing needs attention.
    ///
    /// A required update wins, since only updating the app ends it, and it reads as offline.
    /// Offline comes next, because every run ends offline without a request while the app
    /// cannot reach the servers. A session the API refused needs a new sign-in whatever the
    /// last run said.
    nonisolated public static func attention(
        status: SyncStatus?, isOffline: Bool, needsSignIn: Bool, updateRequired: Bool, hasSync: Bool = true
    ) -> SyncStatus? {
        // The device catalog has no sync, so there is nothing to report.
        guard hasSync else { return nil }
        if updateRequired { return .updateRequired }
        if isOffline { return .offline }
        if needsSignIn { return .unauthorized }
        switch status {
        case .offline, .unauthorized, .error, .updateRequired: return status
        case .idle, .syncing, nil: return nil
        }
    }

    private let action: (() -> Void)?

    /// - Parameter action: What a press does, or nil for a badge that only shows the state.
    public init(status: SyncStatus, action: (() -> Void)? = nil) {
        self.status = status
        self.action = action
    }

    public var body: some View {
        let tone = Self.tone(status)
        Group {
            if let action {
                Chip(.tone(tone), action: action) { Text(status.label) }
            } else {
                ChipLabel(status.label, kind: .tone(tone))
            }
        }
        // A toolbar has no room for a second line, and the iPad sidebar's header shows the same badge.
        .fixedSize(horizontal: true, vertical: false)
    }

    /// A warning while offline, which fixes itself, and while an update is required, which the
    /// store does for the musician; danger when the musician has to act.
    nonisolated static func tone(_ status: SyncStatus) -> Palette.Token {
        status == .offline || status == .updateRequired ? .warning : .danger
    }
}

extension View {
    /// Adds the sync badge to this screen's toolbar, reading the session and engine from the
    /// environment. Nothing is added while sync needs no attention. `leading` puts it at the
    /// bar's leading edge on iPhone, for a screen whose two buttons fill the trailing edge.
    /// `isShown` false leaves the badge out, as where another place shows it.
    ///
    /// On iPhone and iPad the badge hides while the screen is selecting, at either edge: Select
    /// All, the count, and Done need the whole bar, or the count truncates. The Mac's selection
    /// bar sits in the list, so its window toolbar keeps the badge.
    func syncBadgeToolbar(leading: Bool = false, isShown: Bool = true) -> some View {
        toolbar {
            if isShown {
                ToolbarItem(placement: Self.badgePlacement(leading: leading)) {
                    #if os(macOS)
                        SyncBadgeItem(hidesWhileSelecting: false)
                    #else
                        SyncBadgeItem(hidesWhileSelecting: true)
                    #endif
                }
                .sharedBackgroundVisibility(.hidden)
            }
        }
    }

    private static func badgePlacement(leading: Bool) -> ToolbarItemPlacement {
        #if os(macOS)
            .status
        #else
            leading ? .topBarLeading : .topBarTrailing
        #endif
    }
}

/// The sync badge for the session and engine in the environment, or nothing while sync needs
/// no attention. While an update is required, the badge reopens the prompt to update.
struct SyncBadgeItem: View {
    let hidesWhileSelecting: Bool

    @Environment(AccountSession.self) private var session: AccountSession?
    @Environment(SyncEngine.self) private var engine: SyncEngine?
    @Environment(\.selecting) private var selecting
    @Environment(\.askForUpdate) private var askForUpdate

    var body: some View {
        let shown = SyncBadge.attention(
            status: engine?.status, isOffline: session?.isOffline ?? false, needsSignIn: session?.needsSignIn ?? false,
            updateRequired: session?.updateRequired ?? false, hasSync: session?.isDevice != true)
        if let shown, !(hidesWhileSelecting && selecting?.isCovered == true) {
            if shown == .updateRequired, let session {
                SyncBadge(status: shown) {
                    if let askForUpdate { askForUpdate() } else { session.showUpdatePrompt() }
                }
                .accessibilityLabel(shown.label)
            } else {
                SyncBadge(status: shown)
            }
        }
    }
}
