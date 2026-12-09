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
        /// Escape closed the popover, and focus waits to come back to the button.
        @State private var focusIsPending = false
        @State private var popoverOnScreen = false
        @Environment(\.controlActiveState) private var windowState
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

    /// Whether focus comes back to the button now: once Escape has closed its popover, the popover
    /// is off screen, and the window holds the keyboard again. Focus asked for sooner is lost as
    /// the popover's window hands the keyboard back.
    package nonisolated static func focusReturns(pending: Bool, popoverOnScreen: Bool, windowIsKey: Bool) -> Bool {
        pending && !popoverOnScreen && windowIsKey
    }

    package var body: some View {
        ToolButton(
            systemImage: systemImage, name: name, caption: caption, state: state, isPressed: isPressed, action: action
        )
        #if os(macOS)
            .focused($isFocused)
            .onChange(of: isPresented) { _, shown in
                if shown { focusIsPending = false }
            }
            .onChange(of: focusIsPending) { returnFocus() }
            .onChange(of: popoverOnScreen) { returnFocus() }
            .onChange(of: windowState) { returnFocus() }
            .onChange(of: isEnabled) { _, enabled in
                guard !enabled else { return }
                // A disabled button never takes focus back from Escape.
                focusIsPending = false
                // Focus on the button, or in its popover, would be lost.
                if popoverOnScreen || isFocused { onFocusLeaves() }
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
            .macOpensUnfocused()
            // Unhandled key presses in the popover reach the views around the button, so the
            // popover takes Escape before a page's own Escape can act under it.
            .onKeyPress(.escape, phases: .down) { _ in
                closeOnEscape()
                return .handled
            }
            // Escape can reach the window as its cancel command rather than as a key press.
            .onExitCommand(perform: closeOnEscape)
            .onAppear { popoverOnScreen = true }
            .onDisappear { popoverOnScreen = false }
        #else
            .presentationCompactAdaptation(.popover)
        #endif
    }

    #if os(macOS)
        private func closeOnEscape() {
            isPresented = false
            focusIsPending = true
        }

        private func returnFocus() {
            guard
                Self.focusReturns(
                    pending: focusIsPending, popoverOnScreen: popoverOnScreen, windowIsKey: windowState == .key)
            else { return }
            focusIsPending = false
            // A turn later, so the window has settled the focus it restores on taking the keyboard.
            Task { isFocused = true }
        }
    #endif
}
