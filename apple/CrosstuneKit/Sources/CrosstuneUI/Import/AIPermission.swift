import CrosstuneCommands
import CrosstuneStore
import Foundation
import os

/// What the person answered about sending this kind to be read with AI.
enum AIPermission {
    /// What the import goes on with once the person has answered.
    enum Purpose {
        /// Shows the page of the photos, with the ones that were dropped, and the picker.
        case choosePhotos(PhotoPicker?, dropped: DroppedPhotos)
        /// Sends the photos that wait, and also the ones that failed unless `onlyWaiting`.
        case readPhotos(onlyWaiting: Bool)
        case readText(UntidyText)
    }

    /// Photos that were dropped, without the ones that there was no room for.
    struct DroppedPhotos {
        var photos: [ChosenPhoto] = []
        var leftOutCount = 0
    }

    /// A list as text, from the person's clipboard or from a file, and what the device found in it.
    struct UntidyText {
        let text: String
        let list: ListRead
        let isFile: Bool

        var key: TextKey { TextKey(text) }
        var permission: ImportPage.Permission { isFile ? .textFile : .text }
        /// What the review is made from. A file is read again each time.
        var basis: ImportBasis? { isFile ? nil : .text(text) }
    }

    /// Reads the stored answer. Ask before every send, since the person can take it back on another
    /// device. An answer that cannot be read is no.
    static func isGiven(for kind: AIReadKind, in store: CrosstuneStore) async -> Bool {
        let id = settingsID(clerkUserID: store.userID)
        do {
            return try await store.read { db in storedAIAllowed(try UserSettings.fetchOne(db, key: id), kind: kind) }
        } catch {
            let kind = error as NSError
            Logger(subsystem: "app.crosstune.Crosstune", category: "import")
                .error("The answer about AI could not be read: \(kind.domain, privacy: .public) \(kind.code)")
            return false
        }
    }
}
