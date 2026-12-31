#if os(macOS)
    import AppKit
    import CrosstuneDesign
    import SwiftUI
    import Testing

    /// Every library menu, and every button the menu helpers style beside one, turns the system
    /// focus effect off, so only the library's keyboard ring shows.
    @MainActor @Suite(.serialized) struct MacMenuFocusTests {
        private static var seen: [Bool] = []

        /// Records whether the system focus effect reaches the label it stands in for.
        private struct FocusEffectProbe: View {
            @Environment(\.isFocusEffectEnabled) private var isEnabled

            var body: some View {
                Text(verbatim: "Probe").onAppear { MacMenuFocusTests.seen.append(isEnabled) }
            }
        }

        /// Whether the system focus effect reached each probe in `view` once drawn.
        private func focusEffects(_ view: some View) -> [Bool] {
            Self.seen = []
            let host = NSHostingView(rootView: view.frame(width: 240, height: 120))
            let window = hiddenWindow(size: CGSize(width: 300, height: 200), styleMask: [], appearance: .aqua)
            defer { window.close() }
            window.contentView = host
            window.orderBack(nil)
            for _ in 0..<5 {
                host.layoutSubtreeIfNeeded()
                host.display()
                RunLoop.main.run(until: .now.addingTimeInterval(0.02))
            }
            return Self.seen
        }

        enum LibraryMenu: CaseIterable {
            case text, icon, popUp, chip

            /// A text menu is drawn with a button beside it.
            var probeCount: Int { self == .text ? 2 : 1 }

            @MainActor @ViewBuilder var view: some View {
                let menu = Menu {
                    Button("Item") {}
                } label: {
                    FocusEffectProbe()
                }
                switch self {
                case .text:
                    HStack {
                        menu
                        Button {
                        } label: {
                            FocusEffectProbe()
                        }
                    }
                    .textButtonMenuAppearance()
                case .icon:
                    menu.iconButtonMenuAppearance()
                case .popUp:
                    MacPopUpMenu(style: MacPopUpStyle()) {
                        Button("Item") {}
                    } label: {
                        FocusEffectProbe()
                    }
                case .chip:
                    ChipMenu(isSet: false) {
                        Button("Item") {}
                    } label: {
                        FocusEffectProbe()
                    }
                }
            }
        }

        @Test(arguments: LibraryMenu.allCases)
        func aMenuDrawsNoSystemRing(_ menu: LibraryMenu) {
            #expect(focusEffects(menu.view) == Array(repeating: false, count: menu.probeCount))
        }
    }
#endif
