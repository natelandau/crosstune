#if DEBUG
    import CrosstuneAuth
    import CrosstuneStore
    import Foundation
    import GRDB
    import SwiftUI

    /// The screens that show what this device kept for an account no one is signed in to, over
    /// sample data in place of an account session. Debug builds only.
    struct SampleKeptData: View {
        let screen: SampleScreen

        @State private var showsReview = false

        var body: some View {
            switch screen {
            case .accountDeleted, .accountDeletedConfirm:
                AccountDeletedScreen(model: Self.model(items: Self.items), onClose: {}, isSheet: false)
            case .accountDeletedEmpty:
                AccountDeletedScreen(model: Self.model(items: []), onClose: {}, isSheet: false)
            case .accountDeletedUpdate:
                AccountDeletedScreen(
                    model: Self.model(items: [], open: Self.openWrittenByNewerBuild), onClose: {}, isSheet: false)
            default:
                SignedOutView(reason: .returning, keptAccounts: Self.accounts)
                    .opensForSample(.keptWorkReview) { showsReview = true }
                    .sheet(isPresented: $showsReview) {
                        KeptWorkReview(folders: [Self.model(items: Self.items)]) { showsReview = false }
                    }
            }
        }

        /// One folder of each kind, so the page shows both notices.
        private static let accounts = [
            KeptAccounts.Account(userID: "user_sample_kept", isDeleted: false),
            KeptAccounts.Account(userID: "user_sample_deleted", isDeleted: true),
        ]

        /// Two recordings and a scan, named for sample tunes, with fixed lengths and dates.
        private static var items: [LocalOnlyItem] {
            let titles = SampleCatalog.entries.prefix(2).map(\.tune.title)
            return [
                LocalOnlyItem(
                    kind: .recording, id: "sample-kept-1", title: titles[0], durationMs: 94_000,
                    addedAt: SampleCatalog.now),
                LocalOnlyItem(
                    kind: .recording, id: "sample-kept-2", title: titles[1], durationMs: 187_000,
                    addedAt: SampleCatalog.now),
                LocalOnlyItem(
                    kind: .scan, id: "sample-kept-3", title: titles[0], durationMs: nil, addedAt: SampleCatalog.now),
            ]
        }

        /// A model that lists `items` from the sample catalog, or nothing with no items, and
        /// removes nothing.
        private static func model(
            items: [LocalOnlyItem],
            open: (@Sendable () async throws -> CrosstuneStore?)? = nil
        ) -> KeptDataModel {
            KeptDataModel(
                userID: "user_sample_deleted", list: { _ in items },
                open: { _, _ in
                    if let open { return try await open() }
                    return items.isEmpty ? nil : try await SampleCatalog.makeStore()
                },
                remove: { _ in })
        }

        /// Opens a folder a newer version wrote, which throws as such a folder does on a device.
        @Sendable
        private static func openWrittenByNewerBuild() async throws -> CrosstuneStore? {
            let root = FileManager.default.temporaryDirectory.appending(
                path: "crosstune-sample-newer-\(UUID().uuidString)", directoryHint: .isDirectory)
            let store = try CrosstuneStore.open(userID: "user_sample_deleted", root: root)
            let path = store.database.path
            try store.close()
            let database = try DatabaseQueue(path: path)
            try await database.write { db in
                try db.execute(sql: "INSERT INTO grdb_migrations (identifier) VALUES ('sample-newer-version')")
            }
            try database.close()
            return try CrosstuneStore.open(userID: "user_sample_deleted", root: root)
        }
    }
#endif
