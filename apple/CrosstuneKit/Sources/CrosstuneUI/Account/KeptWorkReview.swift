import CrosstuneAuth
import CrosstuneDesign
import CrosstuneStore
import SwiftUI

/// The Review of unsent work kept for accounts no one is signed in to: one section per kept
/// folder, each listing what the server lacks, with Export, and Delete after a confirmation. Show
/// it only after the device owner check passes.
public struct KeptWorkReview: View {
    nonisolated public static let title = "Recordings on This Device"
    /// Shown by the system in the device owner prompt. The Mac completes "Crosstune is trying to".
    #if os(macOS)
        nonisolated public static let ownerCheckReason = "show recordings saved on this device"
    #else
        nonisolated public static let ownerCheckReason = "Show recordings saved on this device"
    #endif
    nonisolated public static let delete = RowActionText.delete
    nonisolated public static let close = SheetCloseButton.close
    nonisolated public static let deleteConfirmTitle = "Delete these recordings?"
    nonisolated public static let deleteConfirmMessage =
        "They haven't uploaded, so they are not saved anywhere else. This cannot be undone."
    nonisolated public static let deleteConfirm = "Delete"
    nonisolated public static let deleteCancel = "Cancel"

    /// What VoiceOver calls a section's Delete, by the section's place and size, so several
    /// sections' buttons differ without naming whose folder each one is.
    nonisolated static func deleteAccessibilityLabel(section: Int, itemCount: Int) -> String {
        "Delete list \(section), \(StatsCopy.count(itemCount, "item", "items"))"
    }

    /// What a kept folder's section lists: only what the server lacks, since the rest returns with
    /// the account's next sign-in.
    @Sendable
    static func listedItems(in store: CrosstuneStore) async throws -> [LocalOnlyItem] {
        try await store.listWorkServerLacks()
    }

    private let onClose: () -> Void
    @State private var folders: [KeptDataModel]

    @Environment(\.spacing) private var spacing

    /// Shows the unsent work this device kept for each of `userIDs`, users no one is signed in as.
    ///
    /// - Parameter onClose: Closes the Review, when the person chose Close or deleted every folder.
    #if DEBUG
        /// Shows `folders`, for the sample screens.
        init(folders: [KeptDataModel], onClose: @escaping () -> Void) {
            self.onClose = onClose
            _folders = State(initialValue: folders)
        }
    #endif

    public init(session: AccountSession, userIDs: [String], onClose: @escaping () -> Void) {
        self.onClose = onClose
        _folders = State(
            initialValue: userIDs.map { userID in
                KeptDataModel(
                    userID: userID, list: Self.listedItems,
                    sharedItems: { session.sharedItemsNotYetAdded.items($0) },
                    open: { try await session.openKeptStore(of: $0, onClosedForRemoval: $1) },
                    remove: { try await session.removeKeptData(of: $0) },
                    close: { try session.closeKeptStore($0) })
            })
    }

    public var body: some View {
        #if os(macOS)
            MacSheet(
                title: Self.title, size: .fitted(.standard), cancel: .cancel(Self.close) { onClose() }, primary: nil
            ) {
                sections
            }
            .interactiveDismissDisabled(isDeleting)
            .shellSheet()
        #else
            NavigationStack {
                ScrollView {
                    sections
                        .padding(.horizontal, spacing.sectionGap)
                        .padding(.vertical, spacing.stackGap)
                }
                .pageBackground()
                .navigationTitle(Self.title)
                .navigationBarTitleDisplayMode(.inline)
                .keptDataCloseButton(onClose)
            }
            .interactiveDismissDisabled(isDeleting)
            .shellSheet()
        #endif
    }

    /// True while any folder's Delete runs, so a swipe cannot close the Review partway through.
    private var isDeleting: Bool { folders.contains(where: \.isDeleting) }

    private var sections: some View {
        VStack(alignment: .leading, spacing: spacing.sectionGap) {
            ForEach(folders.enumerated(), id: \.element.userID) { index, folder in
                KeptFolderSection(model: folder, section: index + 1) { deleted(folder) }
            }
        }
    }

    private func deleted(_ folder: KeptDataModel) {
        folders.removeAll { $0 === folder }
        if folders.isEmpty { onClose() }
    }
}

/// One kept folder in ``KeptWorkReview``: what the server lacks, Export, and Delete. It holds the
/// folder's store open, read-only, while it shows.
private struct KeptFolderSection: View {
    let model: KeptDataModel
    /// The section's place on the screen, counted from 1.
    let section: Int
    let onDeleted: () -> Void

    @Environment(\.spacing) private var spacing

    var body: some View {
        KeptDataContents(
            model: model, listSpacing: spacing.stackGap,
            deleteText: .init(
                button: KeptWorkReview.delete,
                accessibilityLabel: KeptWorkReview.deleteAccessibilityLabel(
                    section: section, itemCount: model.contents.count),
                confirmTitle: KeptWorkReview.deleteConfirmTitle, confirmMessage: KeptWorkReview.deleteConfirmMessage,
                confirm: KeptWorkReview.deleteConfirm, cancel: KeptWorkReview.deleteCancel),
            onDeleted: onDeleted
        )
        .frame(maxWidth: .infinity)
        .loadsKeptData(model)
        .onChange(of: model.isRemoved) { _, isRemoved in if isRemoved { onDeleted() } }
    }
}
