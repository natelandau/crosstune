#if os(macOS)
    import AppKit
    import CrosstuneCommands
    import CrosstuneStore
    import CrosstuneTestSupport
    import Foundation
    import SwiftUI
    import Testing

    @testable import CrosstuneUI

    @MainActor @Observable
    private final class PickerVisit {
        var closes = 0
    }

    /// Asks for the picker through the tune screen's action, as the start card does.
    private struct PickerOpener: View {
        let visit: PickerVisit
        let tuneID: String

        @Environment(\.tuneScreenActions) private var actions

        var body: some View {
            Color.clear
                .frame(width: 700, height: 600)
                .onAppear {
                    actions.linkRecording?(
                        LinkRecordingRequest(
                            tuneID: tuneID, tuneTitle: "Forked Deer", uploadLimits: nil,
                            reportLateFailure: { _ in true }, onClose: { visit.closes += 1 }))
                }
        }
    }

    /// One visit to the Link Recording picker on the Mac, driven through the sheet the musician
    /// sees: a link, a move with its question, an undo, then Done.
    @MainActor @Suite(.serialized) struct LinkRecordingFlowTests {
        private let root = TemporaryRoot()

        @Test func linksMovesAndUndoesInOneVisit() async throws {
            let store = try root.open()
            // SQLite reports a file removed while it is open, and the folder goes with the test.
            defer { #expect(throws: Never.self) { try store.close() } }
            let commands = Commands(store: store)
            let thisTune = try await commands.createTune(
                TuneInput(title: "Forked Deer"), userTune: UserTuneInput(status: "known"), at: noon
            ).tuneID
            let sallyAnn = try await commands.createTune(
                TuneInput(title: "Sally Ann"), userTune: UserTuneInput(status: "known"), at: noon
            ).tuneID
            try await store.write { writer in
                try writer.put(
                    Recording(
                        id: "porch", tuneID: nil, source: "microphone", addedAt: noon, label: "Porch", state: "ready"),
                    at: noon)
                try writer.put(
                    Recording(
                        id: "barn", tuneID: sallyAnn, source: "microphone", addedAt: noon, label: "Barn",
                        state: "ready"), at: noon)
            }
            func tuneID(of id: String) async throws -> String? {
                try await store.read { db in try Recording.fetchOne(db, key: id) }?.tuneID
            }

            let stopAccessibility = buildAccessibilityElements()
            defer { stopAccessibility() }
            let visit = PickerVisit()
            let window = hiddenWindow(
                size: CGSize(width: 700, height: 600), styleMask: [.titled], appearance: .aqua, reportsKey: true)
            defer {
                window.contentView = nil
                window.close()
            }
            window.contentView = NSHostingView(
                rootView: PickerOpener(visit: visit, tuneID: thisTune)
                    .modifier(LinkRecordingSheets())
                    .environment(\.store, store))
            window.orderFrontRegardless()
            try await eventually { window.attachedSheet != nil }
            let sheet = try #require(window.attachedSheet)

            try await eventually {
                accessibilityElement(in: sheet) { $0 == LinkRecordingText.notLinked } != nil
                    && accessibilityElement(in: sheet) { $0 == LinkRecordingText.otherTunes } != nil
            }

            try pressAccessibilityElement(row("Porch", action: LinkRecordingPickerRow.linkAction, in: sheet))
            try await eventually { try await tuneID(of: "porch") == thisTune }
            try await eventually { row("Porch", action: LinkRecordingPickerRow.removeAction, in: sheet) != nil }

            try pressAccessibilityElement(row("Barn", action: LinkRecordingPickerRow.linkAction, in: sheet))
            try await eventually { sheet.attachedSheet != nil }
            #expect(try await tuneID(of: "barn") == sallyAnn, "nothing moves before the answer")
            let question = try #require(sheet.attachedSheet)
            let move = try #require(button(LinkRecordingText.move, in: question.contentView))
            move.performClick(nil)
            try await eventually { try await tuneID(of: "barn") == thisTune }

            try pressAccessibilityElement(row("Porch", action: LinkRecordingPickerRow.removeAction, in: sheet))
            try await eventually { try await tuneID(of: "porch") == nil }
            #expect(try await tuneID(of: "barn") == thisTune)

            try pressAccessibilityElement(accessibilityElement(in: sheet) { $0 == PickerText.done })
            try await eventually { window.attachedSheet == nil }
            try await eventually { visit.closes == 1 }
        }

        /// The row for the recording titled `title`, named for `action` as VoiceOver reads it.
        private func row(_ title: String, action: String, in sheet: NSWindow) -> NSObject? {
            accessibilityElement(in: sheet) { $0.hasPrefix("\(action) \(title),") }
        }

        private func button(_ title: String, in view: NSView?) -> NSButton? {
            guard let view else { return nil }
            if let button = view as? NSButton, button.title == title { return button }
            return view.subviews.lazy.compactMap { button(title, in: $0) }.first
        }
    }
#endif
