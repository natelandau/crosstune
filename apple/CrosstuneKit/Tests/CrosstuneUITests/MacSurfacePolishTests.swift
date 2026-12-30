#if os(macOS)
    import AppKit
    import CrosstuneStore
    import CrosstuneTestSupport
    import SwiftUI
    import Testing

    @testable import CrosstuneUI

    @MainActor
    struct MacSurfacePolishTests {
        @Test func aListRowOffersPlayOnlyWithSomethingToPlay() async throws {
            let (playable, silent) = (SampleCatalog.entries[0], SampleCatalog.entries[1])
            let stopAccessibility = buildAccessibilityElements()
            defer { stopAccessibility() }
            let window = hiddenWindow(
                size: CGSize(width: 200, height: 200), styleMask: [.titled], appearance: .aqua, reportsKey: true)
            defer {
                window.contentView = nil
                window.close()
            }
            window.contentView = NSHostingView(
                rootView: VStack {
                    ListRowPlayButton(
                        entry: bareListEntry(tune: playable.tune, userTune: playable.userTune),
                        action: .play(sampleRecordingItem()), listID: "l1")
                    ListRowPlayButton(
                        entry: bareListEntry(tune: silent.tune, userTune: silent.userTune), action: nil, listID: "l1")
                })
            window.orderFrontRegardless()
            let play = ListRowText.playLabel(tuneTitle: playable.tune.title, loaded: false)
            try await eventually { accessibilityElement(in: window) { $0 == play } != nil }
            #expect(accessibilityElement(in: window) { $0.contains(silent.tune.title) } == nil)
        }

        /// A list's tune row draws its key and play the same on every platform: the row keeps its
        /// key, and play sits after it outside any Mac-only branch.
        @Test func listRowDrawsPlayOnEveryPlatform() throws {
            let text = SourceScan.withoutComments(
                try SourceScan.text(at: SourceScan.url(of: "Lists/ListScreen.swift")))
            #expect(SourceScan.macCompiled(text).contains("ListRowPlayButton(entry: entry"))
            #expect(SourceScan.iOSCompiled(text).contains("ListRowPlayButton(entry: entry"))
            #expect(SourceScan.macOSRegions(of: text).contains("ListRowPlayButton(") == false)
            #expect(text.contains("onHover") == false)
        }
    }
#endif
