import CrosstuneAnalytics
import TipKit

/// Tells TipKit what the musician did, read from the analytics events the app already sends, so
/// no action site knows about tips. An action unlocks the tip that explains what comes next, and
/// doing what a tip teaches ends that tip for good.
public enum TipEvents {
    /// The tip `event` unlocks, if any.
    nonisolated static func tip(for event: AnalyticsEvent) -> AppTipName? {
        switch event {
        case .tuneCreated: .tuneActions
        case .importCompleted(_, _, let added, _, _, _) where added > 0: .tuneActions
        case .tunesAddedToList: .listOrder
        case .listCreated(_, let count) where count > 0: .listOrder
        case .tuneArchived, .bulkEditApplied(.archive, _, _, archived: true): .archivedTunes
        case .linkAdded, .recordingFiled, .archiveRecordingSaved: .recordingActions
        case .recordingSaved(_, _, let tuneID) where tuneID != nil: .recordingActions
        default: nil
        }
    }

    /// The tip whose lesson `event` shows the musician has learned, if any.
    nonisolated static func completedTip(for event: AnalyticsEvent) -> AppTipName? {
        switch event {
        case .tuneArchived: .tuneActions
        case .listReordered: .listOrder
        case .loopSet: .loops
        case .catalogFiltered(.archived): .archivedTunes
        case .tuneStatusChanged: .tuneDetails
        case .tuneEdited(let fields, _) where fields.contains(where: propertyButtonFields.contains): .tuneDetails
        default: nil
        }
    }

    /// The fields the buttons under a tune's title and their menus change: status, type, time
    /// signature, genre, and tunings with their capos.
    private nonisolated static let propertyButtonFields: Set<TuneField> = [
        .status, .tuneType, .timeSignature, .genre, .tuning, .capo,
    ]

    /// An analytics observer that donates each unlocking event and ends each completed tip. Use
    /// it only once TipKit is configured.
    public nonisolated static var observer: @Sendable (AnalyticsEvent) -> Void {
        { event in
            if let name = tip(for: event) { AppTips.unlockEvent(for: name)?.sendDonation() }
            if let name = completedTip(for: event) { AppTips.tip(name).invalidate(reason: .actionPerformed) }
        }
    }
}
