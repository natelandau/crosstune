import CrosstuneCommands
import CrosstuneStore
import Foundation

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
    /// device. See ``AIAnswers/isGiven(for:in:)``.
    static func isGiven(for kind: AIReadKind, in store: CrosstuneStore) async -> Bool {
        await AIAnswers.of(store).isGiven(for: kind, in: store)
    }
}
