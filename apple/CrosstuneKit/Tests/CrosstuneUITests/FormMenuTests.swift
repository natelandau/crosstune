#if os(macOS)
    import AppKit
    import CrosstuneDesign
    import CrosstuneTestSupport
    import SwiftUI
    import Testing

    /// A form gives its switches a style of its own, which its menus inherit.
    @MainActor @Suite(.serialized) struct FormMenuTests {
        @Observable final class Choice {
            var value = "First"
        }

        /// A context menu, since a test can read its items without opening it.
        private struct FormWithMenu: View {
            let choice: Choice

            var body: some View {
                GroupedForm {
                    Text(verbatim: "Row")
                        .frame(maxWidth: .infinity, minHeight: 200)
                        .contentShape(.rect)
                        .contextMenu {
                            ForEach(["First", "Second"], id: \.self) { value in
                                Toggle(
                                    value,
                                    isOn: Binding {
                                        choice.value == value
                                    } set: { _ in
                                        choice.value = value
                                    })
                            }
                        }
                }
            }
        }

        @Test func aChoiceInTheMenuOfAFormCanBeChosen() async throws {
            let choice = Choice()
            let window = hiddenWindow(
                size: CGSize(width: 400, height: 300), styleMask: [.borderless], appearance: .aqua)
            defer { window.close() }
            window.contentView = NSHostingView(rootView: FormWithMenu(choice: choice))
            window.orderBack(nil)
            try await eventually { try contextMenu(in: window)?.items.count == 2 }

            let menu = try #require(try contextMenu(in: window))
            menu.update()
            let second = try #require(menu.items.last)
            #expect(second.isEnabled)
            menu.performActionForItem(at: menu.index(of: second))
            #expect(choice.value == "Second")
        }

        /// The menu that AppKit would open for a right-click in the middle of the window.
        private func contextMenu(in window: NSWindow) throws -> NSMenu? {
            let content = try #require(window.contentView)
            let point = CGPoint(x: content.bounds.midX, y: content.bounds.midY)
            let event = try #require(
                NSEvent.mouseEvent(
                    with: .rightMouseDown, location: point, modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            var view = content.hitTest(point)
            while let current = view {
                if let menu = current.menu(for: event) {
                    menu.delegate?.menuNeedsUpdate?(menu)
                    return menu
                }
                view = current.superview
            }
            return nil
        }
    }
#endif
