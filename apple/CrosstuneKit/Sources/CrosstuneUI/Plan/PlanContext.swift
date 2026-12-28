import CrosstuneAnalytics
import CrosstuneStore
import GRDB
import SwiftUI

/// The recording a Plan sheet was opened from, whose export it offers.
struct PremiumSubject: Equatable, Sendable {
    let recordingID: String
}

enum PlanContextAction: Equatable {
    case exportRecording(id: String)
    case exportAll
}

/// The title, line, and export action at the top of the Plan sheet.
struct PlanContext: Equatable {
    let title: String
    let body: String
    let action: PlanContextAction?

    /// A lapsed account's title says that its Premium ended. The recordings body says why a recording
    /// does not fit or play, and pitches Premium when there is room. The recordings context offers the
    /// subject's export, or every recording's while the account holds any.
    nonisolated static func make(
        reason: PremiumReason, hadPremium: Bool, playing: PlayingRecordings, subject: PremiumSubject?
    ) -> PlanContext {
        switch reason {
        case .plan, .scans, .aiReads:
            PlanContext(title: PlanText.premiumPlanTitle, body: PlanText.premiumPitch, action: nil)
        case .recordings:
            PlanContext(
                title: hadPremium ? PlanText.lapsedPremiumTitle : PlanText.premiumRecordingsTitle,
                body: recordingsBody(playing),
                action: subject.map { .exportRecording(id: $0.recordingID) } ?? (playing.counted > 0 ? .exportAll : nil)
            )
        }
    }

    nonisolated private static func recordingsBody(_ playing: PlayingRecordings) -> String {
        guard let limit = playing.limit, playing.room == 0 else { return PlanText.premiumPitch }
        return playing.counted > limit
            ? PlanText.overLimitBody(limit, playing.counted) : PlanText.atLimitBody(limit)
    }

    /// Follows `subject` in `store`: nil once its recording is deleted. Until the first read it counts
    /// as live, since it was just tapped.
    @MainActor
    static func liveSubject(_ subject: PremiumSubject, in store: CrosstuneStore) -> LiveQuery<PremiumSubject?> {
        LiveQuery(store, initial: subject) { db in
            try Recording.fetchOne(db, key: subject.recordingID).flatMap { $0.deletedAt == nil ? subject : nil }
        }
    }
}

/// Hands `content` the Plan context for `reason` and `subject`, kept current while shown from the
/// account's plan and, for a subject, the environment's store.
struct PlanContextReader<Content: View>: View {
    let reason: PremiumReason
    let subject: PremiumSubject?
    @ViewBuilder let content: (PlanContext) -> Content

    @Environment(\.store) private var store
    @Environment(\.plan) private var plan
    /// Nil without a subject or a store.
    @State private var query: LiveQuery<PremiumSubject?>?

    /// What restarts the read when it changes.
    private struct ReadKey: Equatable {
        let subject: PremiumSubject?
        let store: ObjectIdentifier?
    }

    var body: some View {
        content(
            PlanContext.make(
                reason: reason, hadPremium: plan?.plan.hadPremium == true, playing: plan.playing,
                subject: query.map(\.value) ?? subject)
        )
        .onChange(of: ReadKey(subject: subject, store: store.map(ObjectIdentifier.init)), initial: true) {
            query = subject.flatMap { subject in store.map { PlanContext.liveSubject(subject, in: $0) } }
        }
    }
}
