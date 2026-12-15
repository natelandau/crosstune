import CrosstuneAnalytics
import CrosstuneStore
import SwiftUI

/// What the tune page hands the Link Recording picker when it asks for it.
public struct LinkRecordingRequest {
    public let tuneID: String
    /// The tune's name, for the move question.
    public let tuneTitle: String
    /// The plain per-file upload cap, so a recording too large to upload says it must be split.
    public let uploadLimits: StorageUsage?
    /// Shows a link or undo that failed after the sheet closed on the page that opened it. False
    /// when that page is gone, so the failure shows somewhere else rather than nowhere.
    public let reportLateFailure: @MainActor (String) -> Bool
    /// Hears that the sheet has closed and its writes have finished, so the page can put focus
    /// back once it shows what the picker wrote.
    public let onClose: @MainActor () -> Void

    public init(
        tuneID: String, tuneTitle: String, uploadLimits: StorageUsage?,
        reportLateFailure: @escaping @MainActor (String) -> Bool, onClose: @escaping @MainActor () -> Void
    ) {
        self.tuneID = tuneID
        self.tuneTitle = tuneTitle
        self.uploadLimits = uploadLimits
        self.reportLateFailure = reportLateFailure
        self.onClose = onClose
    }
}

/// The control on the tune page that takes focus back once the Link Recording picker closes.
enum LinkRecordingFocusTarget: Equatable, Sendable {
    /// The start card's Link Recording button.
    case startCard
    /// The Recordings "+" menu.
    case addMenu

    /// Whether this control takes focus from a fresh request. The start card's button takes it
    /// only while the card shows. The "+" menu takes it whenever it shows, which covers a card
    /// that took focus and then turned into the Recordings box, as when a link lands after Done.
    nonisolated func takesFocus(startCardShows: Bool) -> Bool {
        self == .addMenu || startCardShows
    }

    /// Whether taking focus ends the request. The card leaves it, so the "+" menu that may
    /// replace the card still takes it until it lapses.
    nonisolated var endsRequest: Bool { self == .addMenu }
}

/// A request for focus to come back to the tune page, made once the picker's writes have
/// finished. It lapses quickly, so a control that appears much later, such as one scrolled into
/// a lazy list, never takes focus from it.
struct LinkRecordingFocusRequest: Equatable, Sendable {
    /// Long enough for the page to read the picker's last write, short enough that no later visit
    /// acts on it.
    nonisolated static let lifetime: TimeInterval = 1

    let issuedAt: Date

    nonisolated func isFresh(at now: Date) -> Bool {
        now.timeIntervalSince(issuedAt) < Self.lifetime
    }
}

/// One showing of the Link Recording picker: what the page asked for, and the picker that
/// serves it, held by the presenter so it can close the picker once the sheet has gone.
private struct LinkRecordingVisit {
    let request: LinkRecordingRequest
    let picker: LinkRecordingPickerModel
}

/// The Link Recording picker the tune screen asks for, presented once, over the whole shell.
struct LinkRecordingSheets: ViewModifier {
    @State private var linking: LinkRecordingRequest?
    /// A write that failed after both the sheet and the page that opened it had gone.
    @State private var orphanedFailure: String?
    @State private var source = UUID()
    @Environment(\.tuneScreenActions) private var tuneScreenActions
    @Environment(\.store) private var store
    @Environment(\.analytics) private var analytics

    func body(content: Content) -> some View {
        // Read during the body: the environment reads its default once the body has returned.
        let store = store
        let analytics = analytics
        content
            .environment(\.tuneScreenActions, withLinkRecording)
            .pickerSheet(
                request: $linking,
                makeModel: { request in store.map { visit(for: request, store: $0, analytics: analytics) } },
                close: closed,
                sheet: { LinkRecordingSheet(model: $0.picker, uploadLimits: $0.request.uploadLimits) }
            )
            .coversShell(orphanedFailure != nil)
            .alert(CatalogModel.actionFailed, item: $orphanedFailure) { _ in
            } message: { failure in
                Text(failure)
            }
    }

    /// The tune screen's actions as set further out, with Link Recording opening its picker.
    private var withLinkRecording: TuneScreenActions {
        tuneScreenActions.supplied(by: source) { actions in
            actions.linkRecording = { request in linking = request }
        }
    }

    private func visit(
        for request: LinkRecordingRequest, store: CrosstuneStore, analytics: AnalyticsClient
    ) -> LinkRecordingVisit {
        let picker = LinkRecordingPickerModel(
            store: store, tuneID: request.tuneID, tuneTitle: request.tuneTitle, analytics: analytics,
            onLateFailure: { message in
                if !request.reportLateFailure(message) { orphanedFailure = message }
            })
        return LinkRecordingVisit(request: request, picker: picker)
    }

    /// Reports the close once the picker's writes have finished, so the page puts focus back
    /// after it shows what the picker wrote.
    private func closed(_ shown: LinkRecordingVisit) {
        shown.picker.close(onSettled: shown.request.onClose)
    }
}

extension TuneModel {
    /// What the start card and the Recordings "+" menu ask the picker for: a late failure shows
    /// under this page's media, and focus comes back to the page once the picker closes.
    func linkRecordingRequest(for detail: TuneDetail) -> LinkRecordingRequest {
        LinkRecordingRequest(
            tuneID: detail.tune.id, tuneTitle: detail.tune.title, uploadLimits: detail.uploadLimits,
            reportLateFailure: { [weak self] message in
                guard let self else { return false }
                reportMediaFailure(message)
                return true
            },
            onClose: { [weak self] in
                self?.linkRecordingFocus = LinkRecordingFocusRequest(issuedAt: .now)
            })
    }
}

extension View {
    /// Takes keyboard and VoiceOver focus as `target` when the Link Recording picker closes and
    /// this control is the one the page shows.
    func takesFocusAfterLinkRecording(_ model: TuneModel, as target: LinkRecordingFocusTarget) -> some View {
        modifier(LinkRecordingFocusReturn(model: model, target: target))
    }
}

private struct LinkRecordingFocusReturn: ViewModifier {
    let model: TuneModel
    let target: LinkRecordingFocusTarget

    @FocusState private var focused: LinkRecordingFocusTarget?
    @AccessibilityFocusState private var accessibilityFocused: Bool

    func body(content: Content) -> some View {
        content
            #if os(macOS)
                .macFocusTarget($focused, equals: target)
            #else
                .focused($focused, equals: target)
            #endif
            .accessibilityFocused($accessibilityFocused)
            // The "+" menu can arrive while the sheet is still up, as the start card turns into
            // the Recordings box, so the request may come before or after this control appears.
            .onAppear(perform: take)
            .onChange(of: model.linkRecordingFocus) { take() }
    }

    private func take() {
        guard let request = model.linkRecordingFocus else { return }
        guard request.isFresh(at: .now) else {
            model.linkRecordingFocus = nil
            return
        }
        let startCardShows = model.shown.map(TunePageColumn.startsWithCard) ?? false
        guard target.takesFocus(startCardShows: startCardShows) else { return }
        if target.endsRequest { model.linkRecordingFocus = nil }
        // A turn later, so the window has settled the focus it restores as the sheet goes.
        Task {
            focused = target
            accessibilityFocused = true
        }
    }
}
