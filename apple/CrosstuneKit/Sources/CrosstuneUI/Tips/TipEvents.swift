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
        case .importCompleted(_, let added, _, _) where added > 0: .tuneActions
        case .tunesAddedToList: .listOrder
        case .listCreated(_, let count) where count > 0: .listOrder
        case .tuneArchived, .bulkEditApplied(.archive, _, _, archived: true): .archivedTunes
        default: nil
        }
    }

    /// The tip whose lesson `event` shows the musician has learned, if any.
    nonisolated static func completedTip(for event: AnalyticsEvent) -> AppTipName? {
        switch event {
        case .tuneArchived: .tuneActions
        case .listReordered: .listOrder
        case .linkRemoved: .linkOptions
        case .loopSet: .loops
        case .catalogFiltered(.archived): .archivedTunes
        default: nil
        }
    }

    /// An analytics observer that donates each unlocking event and ends each completed tip. Use
    /// it only once TipKit is configured.
    public nonisolated static var observer: @Sendable (AnalyticsEvent) -> Void {
        { event in
            if let name = tip(for: event) { AppTips.unlockEvent(for: name)?.sendDonation() }
            if let name = completedTip(for: event) { AppTips.tip(name).invalidate(reason: .actionPerformed) }
        }
    }
}
