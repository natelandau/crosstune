import CrosstuneAnalytics
import CrosstuneDesign
import CrosstuneDiagnostics
import CrosstuneStore
import Foundation
import Observation
import SwiftUI
import os

/// A free plan's recording places around the saves one window makes: how many are left before each
/// file of a batch, and the banner a save shows when it fills the last one. The shell owns it, so the
/// banner outlasts the screen or sheet that saved.
///
/// A save never depends on it. When the places cannot be read, every save goes ahead and only the
/// banner is left out.
@MainActor
@Observable
final class RecordingPlaces {
    typealias Read = @Sendable (CrosstuneStore) async throws -> PlayingRecordings

    /// The message that the last place was filled, until it is shown for its full time or taken.
    var banner: UndoBannerItem?
    /// Opens the Plan sheet from the banner.
    @ObservationIgnored weak var premium: PremiumPresenter?

    private let store: CrosstuneStore
    private let analytics: AnalyticsClient
    private let diagnostics: DiagnosticsClient
    private let readPlaying: Read
    /// The recording last reported, since saving a link twice gives the recording it already made.
    @ObservationIgnored private var reportedID: String?
    private static let logger = Logger(subsystem: "app.crosstune.Crosstune", category: "recording-places")

    init(
        store: CrosstuneStore, analytics: AnalyticsClient = .noop, diagnostics: DiagnosticsClient = .noop,
        readPlaying: @escaping Read = { store in
            try await store.read { db in
                // Without a limit there are no places, so the rows have nothing to say.
                let isDevice = store.isDevice
                let plan =
                    isDevice
                    ? Plan.forDevice(try DevicePremium.current(db), now: .now)
                    : Plan.from(try Entitlement.current(db), now: .now)
                guard let limit = plan.recordingLimit else { return .unknown }
                return .from(
                    rows: try RecordingLimitRow.fetchAllRecordings(db), limit: limit, countsUnaccepted: isDevice)
            }
        }
    ) {
        self.store = store
        self.analytics = analytics
        self.diagnostics = diagnostics
        self.readPlaying = readPlaying
    }

    /// The recordings that play, read from the store now, since the plan model may not have seen the
    /// last save yet. With no limit the rows are not read, so nothing is counted. Nil when they cannot
    /// be read, which is reported.
    func current() async -> PlayingRecordings? {
        do {
            return try await readPlaying(store)
        } catch {
            // Signing out closes the store while a recorder it ends still saves.
            guard !store.isClosed else { return nil }
            Self.logger.error("The recording places could not be read: \(error)")
            diagnostics.report(error, area: .plan)
            return nil
        }
    }

    /// Shows the banner, and reports it, when one of the recordings just saved holds the last place.
    /// The count alone cannot tell, since another save or a sync can land before the read. Call it
    /// once for each save, and once for a whole batch.
    func saved(_ ids: [String]) async {
        guard !ids.isEmpty, let playing = await current(), let limit = playing.limit,
            let lastPlaceID = playing.lastPlaceID, ids.contains(lastPlaceID), lastPlaceID != reportedID
        else { return }
        reportedID = lastPlaceID
        analytics.send(.recordingLimitReached)
        banner = UndoBannerItem(message: PlanText.lastPlaceFilled(limit), actionTitle: PlanText.seePremium) {
            [weak self] in self?.premium?.present(.recordings, from: .recordingSaved)
        }
    }

    /// Takes the banner away once the plan has room or no limit. Call it when the plan or the
    /// recordings change, since the banner can wait behind a sheet for any time.
    func clearOutdatedBanner() async {
        guard let checked = banner?.id else { return }
        // Read now, since the plan model can still hold the room from before the save.
        guard let playing = await current(), playing.room != 0, banner?.id == checked else { return }
        banner = nil
    }
}

/// Takes an outdated banner away as the recordings that play change. A modifier of its own, so each
/// change redraws this rather than the whole shell.
struct OutdatedPlacesBannerWatch: ViewModifier {
    let places: RecordingPlaces?

    @Environment(\.plan) private var plan

    func body(content: Content) -> some View {
        content.onChange(of: plan.playing) { Task { await places?.clearOutdatedBanner() } }
    }
}
