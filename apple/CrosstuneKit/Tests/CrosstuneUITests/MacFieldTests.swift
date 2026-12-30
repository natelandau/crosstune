#if os(macOS)
    import CrosstuneDesign
    import Foundation
    import SwiftUI
    import Testing

    @testable import CrosstuneUI

    struct MacFieldTests {
        /// The Mac-compiled text of every file the Mac draws, by its path.
        private static func macDrawn() throws -> [(name: String, text: String)] {
            try SourceScan.files().compactMap { file in
                guard let drawn = try MacTypeTests.macDrawn(file) else { return nil }
                return (SourceScan.relative(file), SourceScan.withoutComments(drawn))
            }
        }

        /// The first SwiftUI `TextField(` on `line`, never AppKit's `NSTextField(`.
        private static func swiftUITextField(in line: String) -> Range<String.Index>? {
            line.ranges(of: "TextField(").first { range in
                range.lowerBound == line.startIndex || !line[line.index(before: range.lowerBound)].isLetter
            }
        }

        /// Each `TextField(` call in `text` with the modifier chain that follows it: the call's
        /// own parentheses, then every following line that starts with a `.`.
        static func textFieldChains(in text: String) -> [String] {
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            var chains: [String] = []
            var index = 0
            while index < lines.count {
                guard let start = swiftUITextField(in: lines[index]) else {
                    index += 1
                    continue
                }
                var chain = String(lines[index][start.lowerBound...])
                var depth = chain.count { $0 == "(" } - chain.count { $0 == ")" }
                var next = index + 1
                while depth > 0, next < lines.count {
                    chain += "\n" + lines[next]
                    depth += lines[next].count { $0 == "(" } - lines[next].count { $0 == ")" }
                    next += 1
                }
                // A removed comment leaves a blank line inside a chain, so blanks are skipped.
                var ahead = next
                while ahead < lines.count {
                    let trimmed = lines[ahead].trimmingCharacters(in: .whitespaces)
                    if trimmed.isEmpty {
                        ahead += 1
                        continue
                    }
                    guard trimmed.hasPrefix(".") else { break }
                    chain += "\n" + lines[ahead]
                    ahead += 1
                    next = ahead
                }
                chains.append(chain)
                index = next
            }
            return chains
        }

        /// A Mac grouped form draws a text field's title beside the field and beside any
        /// `LabeledContent` around it, so a field there reads "Violin | Violin tuning". Every
        /// Mac text field hides its label or draws plain, as the title field does, where no title
        /// shows.
        @Test func noMacFieldDrawsItsOwnLabelBesideALabeledContent() throws {
            let plain = [".labelsHidden()", ".textFieldStyle(.plain)", ".textFieldStyle(.macTitleField"]
            var found: [String] = []
            for (name, text) in try Self.macDrawn() {
                for chain in Self.textFieldChains(in: text) where !plain.contains(where: chain.contains) {
                    found.append("\(name): \(chain.split(separator: "\n").first ?? "")")
                }
            }
            #expect(found.isEmpty, "\(found.joined(separator: "\n"))")
        }

        @Test func textFieldChainsFollowModifiersAndArguments() {
            let text = """
                TextField(
                    "A", text: $a)
                    .contentMask()

                    .labelsHidden()
                Text("b")
                NSTextField(wrappingLabelWithString: "")
                TextField("C", text: $c)
                """
            let chains = Self.textFieldChains(in: text)
            #expect(chains.count == 2)
            #expect(chains[0].contains(".labelsHidden()"))
            #expect(chains[1].contains(".labelsHidden()") == false)
        }

        /// The system search field draws apart from the app's own, so a Mac sheet searches with
        /// ``FilterSearchField``.
        @Test func noSearchableInMacSheets() throws {
            let found = try Self.macDrawn().filter { $0.text.contains(".searchable(") }.map(\.name)
            #expect(found.isEmpty, "\(found.joined(separator: "\n"))")
        }

        /// The filters control at rest is a glyph in secondary text; set, it is a set chip whose
        /// count reads on the field it sits in.
        @Test(arguments: [ColorScheme.light, .dark])
        @MainActor func searchFiltersCountReadsOnTheField(scheme: ColorScheme) {
            let field = Palette.hex(.field, scheme)
            let label = MacChip.labelRGB(state: .set, scheme: scheme).hex
            for press in [MacPressState.rest, .hover, .pressed] {
                let tint = MacChip.setTintHex(
                    over: Palette.hex(SearchFiltersStyle.chipBackground, scheme), scheme: scheme, press: press)
                #expect(contrastRatio(label, tint) >= 4.5, "\(press)")
            }
            #expect(contrastRatio(Palette.hex(.textSecondary, scheme), field) >= 3)
        }

        @Test(arguments: [ColorScheme.light, .dark], [false, true])
        @MainActor func popUpValuePassesContrastOnEveryBackground(scheme: ColorScheme, isSet: Bool) {
            let value = MacPopUpStyle.valueRGB(isSet: isSet, scheme: scheme).hex
            for background in [Palette.Token.pageBackground, .surface, .field, .surfaceRaised] {
                #expect(contrastRatio(value, Palette.hex(background, scheme)) >= 4.5, "\(background)")
            }
        }

        @Test func anInvalidFieldIsMarkedFocusedOrNot() {
            let invalid = MacFieldStyle.ringToken(isInvalid: true, isFocused: false)
            #expect(invalid != nil)
            #expect(MacFieldStyle.ringToken(isInvalid: true, isFocused: true) == invalid)
            let focused = MacFieldStyle.ringToken(isInvalid: false, isFocused: true)
            #expect(focused != nil)
            #expect(focused != invalid)
            #expect(MacFieldStyle.ringToken(isInvalid: false, isFocused: false) == nil)
        }

        /// The ring is a non-text indicator, so it holds 3:1 against the fill it rings and the
        /// background around it.
        @Test(arguments: [ColorScheme.light, .dark])
        func focusRingPassesContrast(scheme: ColorScheme) {
            let ring = Palette.rgb(MacControl.focusRingToken, scheme).hex
            for background in [Palette.Token.pageBackground, .surface, .field, .surfaceRaised] {
                #expect(contrastRatio(ring, Palette.hex(background, scheme)) >= 3, "\(background)")
            }
        }

        /// A field's text and prompt read on the fill it takes in each container.
        @Test(arguments: [ColorScheme.light, .dark])
        func fieldsReadOnEveryContainer(scheme: ColorScheme) {
            for container in MacContainer.allCases {
                let fill = Palette.hex(container.controlFill, scheme)
                #expect(contrastRatio(Palette.hex(.textPrimary, scheme), fill) >= 4.5, "text in \(container)")
                #expect(contrastRatio(Palette.hex(.textSecondary, scheme), fill) >= 4.5, "prompt in \(container)")
            }
        }

        /// Fields, pop-ups, segmented tracks, chips, steppers, and the search field take their
        /// fill from the container, never a fixed `field`, so none reads gray on a card.
        @Test func controlsTakeTheirFillFromTheContainer() throws {
            for name in [
                "Mac/MacFieldStyle.swift", "Mac/MacPopUp.swift", "Mac/MacButtonStyle.swift", "Mac/MacSegmented.swift",
                "Mac/MacChip.swift",
                "Mac/MacStepper.swift", "Mac/MacRowStyle.swift", "Components/FilterSearchField.swift",
            ] {
                let text = SourceScan.withoutComments(try SourceScan.text(at: SourceScan.url(of: name)))
                #expect(text.contains("Palette.field") == false, "\(name)")
                #expect(text.contains("@Environment(\\.macContainer)"), "\(name)")
                #expect(text.contains(".macControlEdge("), "\(name)")
            }
        }

        /// Every surface card and footer marks itself, so the controls in it take the raised fill.
        @Test func surfaceCardsMarkTheirContainer() throws {
            for name in ["Mac/MacForm.swift", "Mac/MacActionBar.swift", "Plan/PlanComparison.swift"] {
                let text = SourceScan.withoutComments(try SourceScan.text(at: SourceScan.url(of: name)))
                #expect(text.contains(".macSurfaceContainer()"), "\(name)")
            }
        }
    }
#endif
