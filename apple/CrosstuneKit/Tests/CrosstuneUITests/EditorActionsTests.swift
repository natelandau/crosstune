import CrosstuneDesign
import CrosstuneTestSupport
import SwiftUI
import Testing

@testable import CrosstuneUI

/// The trim and split editors end through one library action bar, which draws each platform's
/// place for Cancel and Save, so neither screen forks its actions by platform.
struct EditorActionsTests {
    private static let editors = ["RecordingScreen/TrimScreen.swift", "RecordingScreen/SplitScreen.swift"]

    private static func code(_ path: String) throws -> String {
        SourceScan.withoutComments(try SourceScan.text(at: SourceScan.url(of: path)))
    }

    @Test func editorsDrawNoPlatformFork() throws {
        for path in Self.editors {
            let text = try Self.code(path)
            #expect(text.contains(try Regex(#"\.editorActions\s*[({]"#)), "\(path) ends through the editor action bar")
            let macOnly = SourceScan.macOSRegions(of: text)
            let iOSOnly = SourceScan.iOSCompiled(text).split(separator: "\n").filter {
                !SourceScan.macCompiled(text).split(separator: "\n").contains($0)
            }.joined(separator: "\n")
            for platformOnly in [macOnly, iOSOnly] {
                for action in ["cancelButton", "saveButton", ".toolbar", ".paneBar"] {
                    #expect(platformOnly.contains(action) == false, "\(path) draws \(action) on one platform only")
                }
            }
        }
    }

    #if os(macOS)
        @MainActor @Observable
        final class UnchangedEditor: RecordingEditorSaving {
            var isConfirming = false
            let isStale = false
            func pressSave() -> TrimModel.SaveAction { .close }
            func save() async throws -> Bool { true }
        }

        private enum Press { case cancel, save }

        @MainActor private final class Presses {
            var all: [Press] = []
        }

        @MainActor @Test func escapePressesCancelAndReturnPressesSave() async throws {
            let presses = Presses()
            let window = hiddenWindow(
                size: CGSize(width: 600, height: 400), styleMask: [.titled], appearance: .aqua, reportsKey: true)
            defer { window.close() }
            window.contentView = NSHostingView(
                rootView: Color.clear.editorActions {
                    Button("Cancel") { presses.all.append(.cancel) }
                } save: {
                    EditorSaveButton(
                        model: UnchangedEditor(), isDisabled: false, confirmTitle: "", confirmAction: "",
                        confirmMessage: "", failure: .constant(nil), failureText: { _ in "" },
                        onLeave: { presses.all.append(.save) }, onDone: {})
                })
            window.orderFrontRegardless()

            let escape = try keyDown("\u{1B}", keyCode: 53, in: window)
            try await eventually { window.performKeyEquivalent(with: escape) }
            try await eventually { presses.all == [.cancel] }

            let returnKey = try keyDown("\r", keyCode: 36, in: window)
            try await eventually { window.performKeyEquivalent(with: returnKey) }
            try await eventually { presses.all == [.cancel, .save] }
        }
    #endif

    /// On the Mac, Return reaches Save through the environment rather than wrapping the Save view,
    /// so a confirm dialog that Save presents inherits no Return.
    @Test func theSaveDialogInheritsNoReturn() throws {
        let actions = SourceScan.macOSRegions(of: try Self.code("Phone/Controls/EditorActions.swift"))
        #expect(actions.contains(".keyboardShortcut(.defaultAction)") == false)

        let save = try Self.code("RecordingScreen/EditorSaveButton.swift")
        let button = try #require(save.range(of: "Button {"))
        let shortcut = try #require(save.range(of: ".keyboardShortcut(shortcut)"))
        let dialog = try #require(save.range(of: ".confirmationDialog("))
        #expect(button.upperBound < shortcut.lowerBound && shortcut.upperBound < dialog.lowerBound)
    }

    /// On the Mac, `openURL` changes on every update while an editor is pushed over the recording
    /// page, so a page body that reads it redraws without end and the app hangs. Only the menu,
    /// which opens the origin, reads it.
    @Test func recordingPageReadsNoOpenURL() throws {
        #expect((try Self.code("RecordingPage/RecordingPage.swift")).contains(#"\.openURL"#) == false)
        #expect(try Self.code("RecordingPage/RecordingPageMenu.swift").contains(#"@Environment(\.openURL)"#))
    }

    /// Split at never takes the one Filled look away from Save, so it draws through the library's
    /// editor main action, with no platform fork of its own.
    @Test func splitMainButtonDrawsNoPlatformFork() throws {
        let text = try Self.code("RecordingScreen/SplitMainButton.swift")
        #expect(text.contains("#if os(") == false)
        #expect(text.contains(".editorMainAction()"))
    }
}
