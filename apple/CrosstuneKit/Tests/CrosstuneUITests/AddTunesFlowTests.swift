#if os(macOS)
    import AppKit
    import CrosstuneAnalytics
    import CrosstuneCommands
    import CrosstuneStore
    import CrosstuneTestSupport
    import SwiftUI
    import Testing

    @testable import CrosstuneUI

    /// Opens Add Tunes as the list's Add Tunes button does.
    private struct AddTunesOpener: View {
        @State var addingTo: String?

        var body: some View {
            Color.clear
                .frame(width: 700, height: 600)
                .tunePickerSheet(addingTo: $addingTo, onLateFailure: { _ in })
        }
    }

    /// One visit to Add Tunes on the Mac, driven through the sheet the musician sees.
    @MainActor @Suite(.serialized) struct AddTunesFlowTests {
        private let root = TemporaryRoot()

        @Test func reportsTheVisitOnceTheSheetIsDismissed() async throws {
            let store = try root.open()
            // SQLite reports a file removed while it is open, and the folder goes with the test.
            defer { #expect(throws: Never.self) { try store.close() } }
            let commands = Commands(store: store)
            _ = try await commands.createTune(
                TuneInput(title: "Forked Deer"), userTune: UserTuneInput(status: "known"), at: noon)
            let listID = try await commands.createList("Jam")
            let sink = RecordingAnalyticsSink()
            let added = AnalyticsEvent.tunesAddedToList(listID: listID, count: 1)

            let stopAccessibility = buildAccessibilityElements()
            defer { stopAccessibility() }
            let window = hiddenWindow(
                size: CGSize(width: 700, height: 600), styleMask: [.titled], appearance: .aqua, reportsKey: true)
            defer {
                window.contentView = nil
                window.close()
            }
            window.contentView = NSHostingView(
                rootView: AddTunesOpener(addingTo: listID)
                    .environment(\.store, store)
                    .environment(\.analytics, sink.client))
            window.orderFrontRegardless()
            try await eventually { window.attachedSheet != nil }
            let sheet = try #require(window.attachedSheet)

            let addRow = "\(TunePickerModel.addAction) Forked Deer"
            try await eventually { accessibilityElement(in: sheet) { $0.hasPrefix(addRow) } != nil }
            try pressAccessibilityElement(accessibilityElement(in: sheet) { $0.hasPrefix(addRow) })
            try await eventually {
                accessibilityElement(in: sheet) { $0.hasPrefix("\(TunePickerModel.removeAction) Forked Deer") }
                    != nil
            }
            #expect(sink.captures.isEmpty, "the visit is reported once, after the sheet closes")

            try pressAccessibilityElement(accessibilityElement(in: sheet) { $0 == PickerText.done })
            try await eventually { window.attachedSheet == nil }
            try await eventually {
                sink.captures == [.init(name: added.name, properties: added.properties)]
            }
        }
    }
#endif
