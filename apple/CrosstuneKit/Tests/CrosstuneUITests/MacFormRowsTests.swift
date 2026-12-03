#if os(macOS)
    import AppKit
    import CrosstuneDesign
    import SwiftUI
    import Testing

    @testable import CrosstuneUI

    @MainActor private final class LeadingEdges {
        var seen: [String: CGFloat] = [:]
    }

    private struct EdgeProbe: ViewModifier {
        let name: String
        let box: LeadingEdges

        func body(content: Content) -> some View {
            content.onGeometryChange(for: CGFloat.self) {
                $0.frame(in: .named("card")).minX
            } action: { x in
                box.seen[name] = x
            }
        }
    }

    @MainActor struct MacFormRowsTests {
        private func edges(_ rows: (LeadingEdges) -> some View) -> [String: CGFloat] {
            let box = LeadingEdges()
            let root = MacFormSection { rows(box) }
                .coordinateSpace(.named("card"))
                .frame(width: 400)
            let host = NSHostingView(rootView: root)
            let window = hiddenWindow(size: CGSize(width: 400, height: 300), styleMask: [], appearance: .aqua)
            defer { window.close() }
            window.contentView = host
            for _ in 0..<5 {
                host.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: .now)
            }
            return box.seen
        }

        /// A pressable row's text starts where a value row's does in the same card, so the rows'
        /// text and the hairlines inset to it line up.
        @Test func aPressableRowsTextLinesUpWithAValueRows() {
            let seen = edges { box in
                Group {
                    LabeledContent {
                        Text(verbatim: "Value")
                    } label: {
                        Text(verbatim: "Setting").modifier(EdgeProbe(name: "value", box: box))
                    }
                    Button {
                    } label: {
                        Text(verbatim: "Opens more").modifier(EdgeProbe(name: "pressable", box: box))
                    }
                    .buttonStyle(.macRow)
                    DisclosureRowButton(action: {}) {
                        LabeledContent {
                            Text(verbatim: "Summary")
                        } label: {
                            Text(verbatim: "Opens a sheet").modifier(EdgeProbe(name: "disclosure", box: box))
                        }
                    }
                }
            }
            #expect(seen["value"] != nil)
            #expect(seen["pressable"] == seen["value"])
            #expect(seen["disclosure"] == seen["value"])
        }

        /// The Stats row at the width the Settings window opens at, with figures that take most of
        /// the row and figures that leave no room beside the label. No figure holds a zero, which
        /// text recognition reads as a letter.
        @Test(arguments: [
            StatsCopy.summaryLine(tunes: 212, lists: 14, recordings: 37, scans: 86, ms: 33_120_000),
            StatsCopy.summaryLine(tunes: 1_212, lists: 114, recordings: 1_137, scans: 1_186, ms: 429_120_000),
        ])
        func anOpensMoreRowShowsItsWholeValue(value: String) async throws {
            let card = MacFormSection { MacSettingsLinkRow(StatsCopy.title, value: value) {} }
                .padding(MacStyle.sheetMargin)

            let text = try await DrawnView(card, size: CGSize(width: MacSettingsTabs.size.width, height: 120)).text()

            #expect(text.contains(StatsCopy.title))
            for figure in value.split(separator: " · ") {
                #expect(text.contains(figure), "\(text)")
            }
        }
    }
#endif
