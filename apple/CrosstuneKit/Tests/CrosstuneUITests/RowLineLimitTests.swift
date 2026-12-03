#if os(macOS)
    import CrosstuneCommands
    import CrosstuneStore
    import SwiftUI
    import Testing

    @testable import CrosstuneUI

    /// At the accessibility text sizes a row shows all of the app's own words, and holds a
    /// person's words to a few lines.
    @MainActor
    struct RowLineLimitTests {
        enum Words: CaseIterable {
            case recordingMeta, dateTitle, tuneNote
            case recordingName, listName, tuneTitle

            var areTheApps: Bool {
                switch self {
                case .recordingMeta, .dateTitle, .tuneNote: true
                case .recordingName, .listName, .tuneTitle: false
                }
            }

            @MainActor @ViewBuilder func row(_ words: String) -> some View {
                switch self {
                case .recordingMeta: MediaRow(glyph: .play, title: "Jam", secondLine: .text(words))
                case .dateTitle:
                    MediaRow(glyph: .play, title: words, titleIsAppText: true, secondLine: .text("0:42"))
                case .tuneNote: tuneRow(title: "Jam", note: words)
                case .recordingName: MediaRow(glyph: .play, title: words, secondLine: .text("0:42"))
                case .listName:
                    ListRow(
                        ListSummary(
                            list: TuneList(createdAt: SampleCatalog.now, name: words, position: 0), count: 1,
                            lastEditedAt: SampleCatalog.now))
                case .tuneTitle: tuneRow(title: words, note: nil)
                }
            }

            @MainActor private func tuneRow(title: String, note: String?) -> some View {
                let tune = Tune(createdAt: SampleCatalog.now, title: title)
                return TuneRow(
                    tune: tune,
                    userTune: UserTune(createdAt: SampleCatalog.now, tuneID: tune.id, status: "learning"),
                    instruments: [], stacked: true, note: note)
            }
        }

        @Test(arguments: Words.allCases)
        func cutsOnlyAPersonsWords(_ words: Words) {
            func height(lines: Int) -> CGFloat {
                let text = Array(repeating: "word", count: lines).joined(separator: "\n")
                return hostedSize(words.row(text), width: 375, textSize: .accessibility5).height
            }
            #expect((height(lines: 20) > height(lines: 10)) == words.areTheApps)
        }

        /// A long typed tuning never hides the capo after it or the next instrument's tuning.
        @Test func showsWhatFollowsALongTuning() {
            let long = Array(repeating: "word", count: 20).joined(separator: "\n")
            func height(capo: Int64? = nil, violin: String? = nil) -> CGFloat {
                var tunings = setTuning([:], instrument: "mandolin", tuning: long, capo: capo)
                tunings = setTuning(tunings, instrument: "violin", tuning: violin, capo: nil)
                let tune = Tune(createdAt: SampleCatalog.now, title: "Jam", tunings: tunings)
                let row = TuneRow(
                    tune: tune,
                    userTune: UserTune(createdAt: SampleCatalog.now, tuneID: tune.id, status: "learning"),
                    instruments: ["mandolin", "violin"], stacked: true)
                return hostedSize(row, width: 375, textSize: .accessibility5).height
            }
            #expect(height(capo: 2) > height())
            #expect(height(violin: "Cross A (AEAE)") > height())
        }
    }
#endif
