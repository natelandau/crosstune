import SwiftUI

/// A ``ToolButton`` whose panel opens in a popover attached to it, headed with the tool's name.
/// Use it for a tool whose panel is a popover on a wide window and on the Mac. The button's
/// action decides what a press opens, so a caller can open the panel in a sheet instead while
/// `isPresented` stays false.
///
/// On the Mac, Escape in the popover closes only the popover, and focus goes back to the button
/// once the popover is gone. Going disabled while the button or its popover holds focus calls
/// `onFocusLeaves`, so the caller can move focus somewhere that can take it.
package struct ToolPopoverButton<Panel: View>: View {
    private let systemImage: String
    private let name: String
    private let caption: String
    private let state: ToolCaptionResult.State
    private let isPressed: Bool
    @Binding private var isPresented: Bool
    private let onFocusLeaves: () -> Void
    private let action: () -> Void
    private let panel: Panel

    #if os(macOS)
        @FocusState private var isFocused: Bool
        @State private var focusReturn = PopoverFocusReturn()
        @Environment(\.isEnabled) private var isEnabled
    #endif

    package init(
        systemImage: String, name: String, caption: String, state: ToolCaptionResult.State = .default,
        isPressed: Bool, isPresented: Binding<Bool>, onFocusLeaves: @escaping () -> Void = {},
        action: @escaping () -> Void, @ViewBuilder panel: () -> Panel
    ) {
        self.systemImage = systemImage
        self.name = name
        self.caption = caption
        self.state = state
        self.isPressed = isPressed
        _isPresented = isPresented
        self.onFocusLeaves = onFocusLeaves
        self.action = action
        self.panel = panel()
    }

    package var body: some View {
        ToolButton(
            systemImage: systemImage, name: name, caption: caption, state: state, isPressed: isPressed, action: action
        )
        #if os(macOS)
            .focused($isFocused)
            .onChange(of: isPresented) { _, shown in
                if shown { focusReturn.isPending = false }
            }
            .takesFocusBack($focusReturn) { isFocused = true }
            .onChange(of: isEnabled) { _, enabled in
                guard !enabled else { return }
                // A disabled button never takes focus back from Escape.
                focusReturn.isPending = false
                // Focus on the button, or in its popover, would be lost.
                if focusReturn.isPopoverOnScreen || isFocused { onFocusLeaves() }
            }
        #endif
        .popover(isPresented: $isPresented, attachmentAnchor: .rect(.bounds), arrowEdge: PageStyle.popoverArrowEdge) {
            #if os(macOS)
                popover
            #else
                // The panel scrolls when it is taller than the room beside the button, as at a
                // large text size, rather than running out of the popover.
                ViewThatFits(in: .vertical) {
                    popover
                    ScrollView { popover }
                        .frame(width: Self.popoverWidth)
                }
            #endif
        }
    }

    private static var popoverWidth: CGFloat { 360 }

    private var popover: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(name)
                #if os(macOS)
                    .font(MacStyle.secondary.weight(.semibold))
                #else
                    .font(.platform(.subheadline).weight(.semibold))
                #endif
                .foregroundStyle(Palette.textSecondary)
                .accessibilityAddTraits(.isHeader)
            panel
        }
        .padding(14)
        .frame(width: Self.popoverWidth)
        #if os(macOS)
            .closesOnEscape($focusReturn) { isPresented = false }
        #else
            .presentationCompactAdaptation(.popover)
        #endif
    }
}

/// Whether the keyboard has to go back to a button from its popover. The button holds it as
/// state, and gives it to `takesFocusBack` on itself and `closesOnEscape` in the popover.
package struct PopoverFocusReturn: Equatable {
    /// Escape closed the popover, and focus waits to come back to the button.
    package var isPending: Bool
    package var isPopoverOnScreen: Bool

    package init(isPending: Bool = false, isPopoverOnScreen: Bool = false) {
        self.isPending = isPending
        self.isPopoverOnScreen = isPopoverOnScreen
    }

    /// Whether focus comes back to the button now: once Escape has closed its popover, the
    /// popover is off screen, and the window holds the keyboard again. Focus asked for sooner is
    /// lost as the popover's window hands the keyboard back.
    package func isDue(windowIsKey: Bool) -> Bool {
        isPending && !isPopoverOnScreen && windowIsKey
    }
}

#if os(macOS)
    extension View {
        /// Gives this button focus through `takeFocus` once Escape has closed its popover.
        package func takesFocusBack(
            _ focusReturn: Binding<PopoverFocusReturn>, takeFocus: @escaping @MainActor () -> Void
        ) -> some View {
            modifier(TakesFocusBack(focusReturn: focusReturn, takeFocus: takeFocus))
        }

        /// Makes Escape in this popover's content close only the popover, through `close`, and send
        /// focus back to its button.
        package func closesOnEscape(
            _ focusReturn: Binding<PopoverFocusReturn>, close: @escaping @MainActor () -> Void
        ) -> some View {
            modifier(ClosesOnEscape(focusReturn: focusReturn, close: close))
        }
    }

    private struct TakesFocusBack: ViewModifier {
        @Binding var focusReturn: PopoverFocusReturn
        let takeFocus: @MainActor () -> Void

        @Environment(\.controlActiveState) private var windowState

        func body(content: Content) -> some View {
            content
                .onChange(of: focusReturn) { returnFocus() }
                .onChange(of: windowState) { returnFocus() }
        }

        private func returnFocus() {
            guard focusReturn.isDue(windowIsKey: windowState == .key) else { return }
            focusReturn.isPending = false
            // A turn later, so the window has settled the focus it restores on taking the keyboard.
            Task { takeFocus() }
        }
    }

    private struct ClosesOnEscape: ViewModifier {
        @Binding var focusReturn: PopoverFocusReturn
        let close: @MainActor () -> Void

        func body(content: Content) -> some View {
            content
                .macOpensUnfocused()
                // Unhandled key presses in the popover reach the views around the button, so the
                // popover takes Escape before a page's own Escape can act under it.
                .onKeyPress(.escape, phases: .down) { _ in
                    closeAndReturnFocus()
                    return .handled
                }
                // Escape can reach the window as its cancel command rather than as a key press.
                .onExitCommand(perform: closeAndReturnFocus)
                .onAppear { focusReturn.isPopoverOnScreen = true }
                .onDisappear { focusReturn.isPopoverOnScreen = false }
        }

        private func closeAndReturnFocus() {
            close()
            focusReturn.isPending = true
        }
    }
#endif
