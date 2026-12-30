#if os(macOS)
    import AppKit
    import CrosstuneDesign
    import CrosstuneStore
    import CrosstuneTestSupport
    import SwiftUI
    import Testing

    @testable import CrosstuneUI

    /// What VoiceOver reads on the pages of the import's sources on the Mac.
    @MainActor
    @Suite(.serialized)
    struct MacSourcePageTests {
        private let root = TemporaryRoot()

        private func openedModel() throws -> ImportModel {
            ImportModel(
                store: try root.open(), analytics: .noop, entry: .settings, isOffline: { false },
                importService: { FakeImportService() })
        }

        /// The labels of `page` in the order that VoiceOver reads them, once `last` is among them.
        private func spokenLabels(of page: some View, upTo last: String) async throws -> [String] {
            let window = hiddenWindow(
                size: CGSize(width: 900, height: 600), styleMask: [.titled], appearance: .aqua, reportsKey: true)
            defer { window.close() }
            let stopAccessibility = buildAccessibilityElements()
            defer { stopAccessibility() }
            let host = NSHostingView(rootView: page)
            window.contentView = host
            window.orderFrontRegardless()
            var labels: [String] = []
            try await eventually {
                labels = []
                _ = accessibilityElement(in: host) { label in
                    labels.append(label)
                    return false
                }
                return labels.contains { $0.contains(last) }
            }
            return labels
        }

        /// The row of a form card draws the label beside the switch, which has the label too.
        @Test func aSwitchInAFormCardIsNamedOnce() async throws {
            let page = MacFormSection {
                Toggle(isOn: .constant(true)) {
                    Text(verbatim: "Name")
                    Text(verbatim: "Help")
                }
                MacSettingsSwitchRow("Setting", help: "More", isOn: .constant(true))
            }
            #expect(try await spokenLabels(of: page, upTo: "Setting") == ["Name, Help", "Setting, More"])
        }

        @Test func whatThePersonGivesIsReadBeforeTheWholeGuide() async throws {
            let model = try openedModel()
            let pages: [(page: AnyView, guide: SourceGuide, content: String)] = [
                (AnyView(PhotosPage(model: model)), .photos, ImportCopy.choosePhotosButton),
                (AnyView(PastePage(model: model)), .paste, ImportCopy.pasteLabel),
                (
                    AnyView(PlaylistPage(model: model, returnKey: HeldReturnKey())), .playlist,
                    ImportCopy.playlistLink
                ),
                (AnyView(FilePage(model: model, pickFile: {})), .file, ImportCopy.chooseFileButton),
            ]
            for (page, guide, content) in pages {
                let labels = try await spokenLabels(of: page, upTo: guide.helpLabel)
                let contentPlace = try #require(labels.lastIndex { $0 == content }, "\(content) in \(labels)")
                let guidePlace = try #require(labels.firstIndex(of: ImportCopy.howItWorks), "\(labels)")
                #expect(contentPlace < guidePlace, "\(labels)")
                let stepPlaces = try guide.steps.map { step in
                    try #require(labels.firstIndex { $0.contains(step) }, "\(step) in \(labels)")
                }
                #expect(stepPlaces == stepPlaces.sorted(), "\(labels)")
                #expect(stepPlaces.allSatisfy { $0 > guidePlace }, "\(labels)")
            }
        }
    }
#endif
