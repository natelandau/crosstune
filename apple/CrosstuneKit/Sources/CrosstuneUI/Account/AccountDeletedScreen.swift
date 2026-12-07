import CrosstuneAnalytics
import CrosstuneAuth
import CrosstuneDesign
import CrosstuneDiagnostics
import CrosstuneStore
import SwiftUI

/// The screen a deleted account's data waits behind on this device: what is here, with Export,
/// and Delete, which alone removes it. The account is gone, so nothing here syncs.
public struct AccountDeletedScreen: View {
    nonisolated public static let title = "Your account was deleted"
    nonisolated public static let bodyWithList =
        "Your Crosstune account no longer exists. These recordings are still on this device. Export them to keep a copy."
    nonisolated public static let bodyEmpty = "Your Crosstune account no longer exists."
    nonisolated public static let deleteEverything = "Delete Everything from This Device"
    nonisolated public static let deleteConfirmTitle = "Delete everything from this device?"
    nonisolated public static let deleteConfirmMessage =
        "These recordings and scans are not saved anywhere else. This cannot be undone."
    nonisolated public static let deleteConfirm = "Delete"
    nonisolated public static let deleteCancel = "Cancel"

    private let onDeleted: () -> Void
    private let onClose: () -> Void
    private let isSheet: Bool
    @State private var model: KeptDataModel

    /// Shows what this device kept for `userID`, whose account was deleted. Present it only for a
    /// user no one is signed in as.
    ///
    /// - Parameters:
    ///   - onDeleted: Runs once the person deleted everything, here or in another window, for a
    ///     presenter to close it.
    ///   - onClose: Runs when the person chose Close, which leaves the data kept.
    ///   - isSheet: Whether a sheet presents it, as the signed-out page's Review does, rather than
    ///     the window showing it in place of the signed-out page.
    public init(
        session: AccountSession, userID: String, onDeleted: @escaping () -> Void = {},
        onClose: @escaping () -> Void, isSheet: Bool
    ) {
        self.onDeleted = onDeleted
        self.onClose = onClose
        self.isSheet = isSheet
        _model = State(
            initialValue: KeptDataModel(
                userID: userID, list: { try await $0.listAudioOnDevice() },
                sharedItems: { session.sharedItemsNotYetAdded.items($0) },
                open: { try await session.openKeptStore(of: $0, onClosedForRemoval: $1) },
                remove: { try await session.removeKeptData(of: $0) },
                close: { try session.closeKeptStore($0) }))
    }

    #if DEBUG
        /// Shows `model`, for the sample screens.
        init(model: KeptDataModel, onClose: @escaping () -> Void, isSheet: Bool) {
            onDeleted = {}
            self.onClose = onClose
            self.isSheet = isSheet
            _model = State(initialValue: model)
        }
    #endif

    public var body: some View {
        screen
            .onChange(of: model.isRemoved) { _, isRemoved in if isRemoved { onDeleted() } }
            #if DEBUG
                .opensForSample(.accountDeletedConfirm, when: model.canDelete) { model.askToDelete() }
            #endif
            .onAppear {
                // In place of the app or the signed-out page, the window changes under VoiceOver,
                // which does not read that change on its own. A sheet is read as it opens.
                if !isSheet { AccessibilityNotification.Announcement(Self.title).post() }
            }
    }

    @ViewBuilder private var screen: some View {
        if isSheet {
            #if os(macOS)
                MacSheet(
                    title: Self.title, size: .fitted(.standard), cancel: .cancel(KeptWorkReview.close) { onClose() },
                    primary: nil
                ) {
                    if model.isLoaded {
                        AccountDeletedContents(model: model, showsHeadline: false, onDeleted: onDeleted)
                    }
                }
                .loadsKeptData(model)
                .interactiveDismissDisabled(model.isDeleting)
                .shellSheet()
            #else
                NavigationStack {
                    page
                        .keptDataCloseButton(onClose)
                }
                .interactiveDismissDisabled(model.isDeleting)
                .shellSheet()
            #endif
        } else {
            #if os(macOS)
                page
                    .walkthroughWindow()
                    .keptDataCloseButton(onClose)
            #else
                NavigationStack {
                    page
                        .keptDataCloseButton(onClose)
                }
            #endif
        }
    }

    private var page: some View {
        CenteredColumnPage {
            if model.isLoaded {
                AccountDeletedContents(model: model, showsHeadline: true, onDeleted: onDeleted)
            }
        }
        .loadsKeptData(model)
    }
}

/// The account-deleted screen under its title: what the account left, Export, and Delete.
private struct AccountDeletedContents: View {
    let model: KeptDataModel
    /// False inside a sheet whose own title already names the screen.
    let showsHeadline: Bool
    let onDeleted: () -> Void

    @Environment(\.spacing) private var spacing

    var body: some View {
        VStack(spacing: spacing(24)) {
            VStack(spacing: spacing(12)) {
                if showsHeadline {
                    BrandMarkHeader(headline: AccountDeletedScreen.title)
                }
                Text(model.contents.isEmpty ? AccountDeletedScreen.bodyEmpty : AccountDeletedScreen.bodyWithList)
                    .font(.platform(.body))
                    .foregroundStyle(.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            KeptDataContents(
                model: model, listSpacing: spacing(24),
                deleteText: .init(
                    button: AccountDeletedScreen.deleteEverything,
                    confirmTitle: AccountDeletedScreen.deleteConfirmTitle,
                    confirmMessage: AccountDeletedScreen.deleteConfirmMessage,
                    confirm: AccountDeletedScreen.deleteConfirm, cancel: AccountDeletedScreen.deleteCancel),
                onDeleted: onDeleted)
        }
    }
}

extension View {
    /// Loads `model` while the view shows, reporting its export to the environment's analytics and
    /// diagnostics, and closes its store when the view leaves.
    func loadsKeptData(_ model: KeptDataModel) -> some View {
        modifier(KeptDataLoading(model: model))
    }
}

private struct KeptDataLoading: ViewModifier {
    let model: KeptDataModel

    @Environment(\.analytics) private var analytics
    @Environment(\.diagnostics) private var diagnostics

    func body(content: Content) -> some View {
        content
            .task {
                model.analytics = analytics
                model.diagnostics = diagnostics
                await model.load()
            }
            .onDisappear { model.closeStore() }
    }
}
