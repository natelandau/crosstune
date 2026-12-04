import CrosstuneVocabulary
import SwiftUI

/// An action the musician can take back, shown in a short banner. System undo (Cmd-Z, the
/// Edit menu, shake) carries the same undo; the banner makes it visible. An item with no undo
/// is a notice, such as why an undo did not run, which can hold a button of its own.
public struct UndoBannerItem: Identifiable {
    /// What the banner's button does.
    enum Action {
        case undo(() -> Void)
        case named(String, () -> Void)
        /// A full-width filled button under the message, for a notice whose button is the next step.
        case filled(String, () -> Void)
    }

    public let id: UUID
    public let message: String
    let action: Action?

    /// The button's Undo, nil on a notice.
    public var undo: (() -> Void)? {
        if case .undo(let undo) = action { undo } else { nil }
    }

    /// The button of a notice, nil on an undo or a notice with no button.
    public var noticeAction: (() -> Void)? {
        switch action {
        case .named(_, let action), .filled(_, let action): action
        case .undo, nil: nil
        }
    }

    /// Runs the banner's button, whatever it is.
    func perform() {
        undo?()
        noticeAction?()
    }

    /// `message` says what happened: "Archived 3 tunes".
    public init(message: String, undo: @escaping () -> Void) {
        self.init(id: UUID(), message: message, action: .undo(undo))
    }

    /// A notice with no Undo.
    public init(message: String) {
        self.init(id: UUID(), message: message, action: nil)
    }

    /// A notice with a button titled `actionTitle`. Its message shows in full, however long.
    public init(message: String, actionTitle: String, action: @escaping () -> Void) {
        self.init(id: UUID(), message: message, action: .named(actionTitle, action))
    }

    /// A notice with a full-width filled button titled `actionTitle` under its message, which
    /// shows in full, however long.
    public init(message: String, filledActionTitle actionTitle: String, action: @escaping () -> Void) {
        self.init(id: UUID(), message: message, action: .filled(actionTitle, action))
    }

    private init(id: UUID, message: String, action: Action?) {
        self.id = id
        self.message = message
        self.action = action
    }

    /// The same banner with its Undo taken away, kept on screen as it was rather than shown anew.
    public func withoutUndo() -> UndoBannerItem {
        UndoBannerItem(id: id, message: message, action: nil)
    }
}

/// A floating banner with a message and its button, Undo or a notice's own, or the message alone.
public struct UndoBanner: View {
    nonisolated public static let undo = "Undo"
    /// How long a banner stays before it leaves on its own.
    nonisolated public static let duration: Duration = .seconds(8)
    /// How long it stays while VoiceOver runs, long enough to hear the message and reach Undo.
    nonisolated public static let voiceOverDuration: Duration = .seconds(20)

    /// How long a banner stays, given whether VoiceOver is running.
    nonisolated public static func timeout(voiceOver: Bool) -> Duration {
        voiceOver ? voiceOverDuration : duration
    }

    /// The button's color on iPhone and iPad, where the banner's glass takes the page's own
    /// appearance rather than the inverse one the Mac banner fills with.
    nonisolated package static let touchButtonColor = Palette.Token.accent

    private let message: String
    /// Nil leaves the button out.
    private let buttonTitle: String?
    /// Nil shows the whole message.
    private let lineLimit: Int?
    /// Whether the button is a full-width filled one under the message.
    private let fillsButton: Bool
    private let onPress: () -> Void

    init(item: UndoBannerItem, onPress: @escaping () -> Void) {
        message = item.message
        self.onPress = onPress
        switch item.action {
        case .undo: (buttonTitle, lineLimit, fillsButton) = (Self.undo, 2, false)
        case .named(let title, _): (buttonTitle, lineLimit, fillsButton) = (title, nil, false)
        case .filled(let title, _): (buttonTitle, lineLimit, fillsButton) = (title, nil, true)
        case nil: (buttonTitle, lineLimit, fillsButton) = (nil, 2, false)
        }
    }

    @Environment(\.spacing) private var spacing
    #if !os(macOS)
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    #endif

    public var body: some View {
        #if os(macOS)
            if fillsButton, let buttonTitle { macFilledBody(buttonTitle) } else { macBody }
        #else
            if fillsButton, let buttonTitle { touchFilledBody(buttonTitle) } else { touchBody }
        #endif
    }

    #if os(macOS)
        /// The primary text color, with the page background's color for its words, fitted to
        /// them, so it reads as a passing notice over either appearance's column.
        private var macBody: some View {
            HStack(spacing: 16) {
                // Messages name lists and tunes.
                Text(message)
                    .contentMask()
                    .font(MacStyle.body)
                    .foregroundStyle(Palette.onInverseSurface)
                    // A narrow column wraps a long tune name rather than cutting it.
                    .lineLimit(lineLimit)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 8)
                if let buttonTitle {
                    Button(action: onPress) {
                        Text(buttonTitle)
                            .font(MacStyle.body.weight(.semibold))
                            .foregroundStyle(Palette.inverseAccent)
                            // A fixed target, since a flexible one would stretch the banner to
                            // the full height of the overlay that holds it.
                            .frame(minHeight: MacStyle.undoBannerHeight)
                            .fixedSize()
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .frame(minHeight: MacStyle.undoBannerHeight)
            .background(Palette.inverseSurface, in: .rect(cornerRadius: 10))
            .elevation(.float)
            .frame(maxWidth: 480)
        }

        /// The message over a full-width filled button, on the banner's inverse surface.
        private func macFilledBody(_ title: String) -> some View {
            VStack(alignment: .leading, spacing: 10) {
                Text(message)
                    .contentMask()
                    .font(MacStyle.body)
                    .foregroundStyle(Palette.onInverseSurface)
                    .fixedSize(horizontal: false, vertical: true)
                Button(action: onPress) {
                    Text(title).frame(maxWidth: .infinity)
                }
                .buttonStyle(.mac(.primary))
            }
            .padding(16)
            .background(Palette.inverseSurface, in: .rect(cornerRadius: 10))
            .elevation(.float)
            .frame(maxWidth: 480)
        }
    #else
        /// The message over a full-width filled button.
        private func touchFilledBody(_ title: String) -> some View {
            VStack(alignment: .leading, spacing: spacing(12)) {
                // Scrolls where the page is too short for it, so the button stays on the page.
                ViewThatFits(in: .vertical) {
                    touchMessage
                    ScrollView { touchMessage }
                }
                Button(title, action: onPress)
                    .buttonStyle(.filled)
                    .controlSize(.large)
            }
            .padding(spacing(16))
            .frame(maxWidth: 480)
            .modifier(GlassCapsule(cornerRadius: ControlMetrics.containerRadius))
        }

        private var touchBody: some View {
            let showsWholeMessage = lineLimit == nil
            // Beside a button, a whole message at the largest text sizes has no width left to read in.
            let stacks = showsWholeMessage && dynamicTypeSize.isAccessibilitySize
            let layout =
                stacks
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                : AnyLayout(HStackLayout(spacing: spacing(12)))
            return layout {
                if showsWholeMessage {
                    // Scrolls where the page is too short for it, so the button stays on the page.
                    ViewThatFits(in: .vertical) {
                        touchMessage
                        ScrollView { touchMessage }
                    }
                } else {
                    touchMessage
                }
                if let buttonTitle {
                    Button(action: onPress) {
                        Text(buttonTitle)
                            .font(.platform(.subheadline, mac: .body).weight(.semibold))
                            .frame(minWidth: minimumTapTarget, minHeight: minimumTapTarget)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Palette.color(Self.touchButtonColor))
                }
            }
            // A notice keeps the height a banner with Undo has.
            .frame(minHeight: minimumTapTarget)
            .padding(.leading, 20)
            .padding(.trailing, 16)
            .padding(.vertical, spacing(showsWholeMessage ? 12 : 4))
            .frame(maxWidth: 480)
            .modifier(GlassCapsule(cornerRadius: showsWholeMessage ? ControlMetrics.containerRadius : nil))
        }

        private var touchMessage: some View {
            // Messages name lists and tunes.
            Text(message)
                .contentMask()
                .font(.platform(.subheadline, mac: .body))
                .lineLimit(lineLimit)
                .fixedSize(horizontal: false, vertical: lineLimit == nil)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    #endif
}

extension EnvironmentValues {
    /// Whether Liquid Glass is drawn. An image renderer cannot draw glass, so a snapshot turns
    /// this off to see the material that replaces it.
    @Entry package var drawsGlass = true
}

extension View {
    /// How a row that Undo restores arrives in a list: from the leading edge, fading in. The
    /// list closes the space it left with `Motion.state`.
    package func restoredRow() -> some View {
        phoneTransition(.move(edge: .leading).combined(with: .opacity))
    }

    /// Shows `item` in a banner at the bottom of this view until the musician takes it, the
    /// banner times out, or a newer item replaces it.
    /// - Parameter timesOut: False for an owner that ends the item on its own deadline.
    public func undoBanner(_ item: Binding<UndoBannerItem?>, timesOut: Bool = true) -> some View {
        modifier(UndoBannerModifier(item: item, timesOut: timesOut))
    }
}

private struct UndoBannerModifier: ViewModifier {
    @Binding var item: UndoBannerItem?
    let timesOut: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.spacing) private var spacing

    #if !os(macOS)
        private var restoreMotion: Animation? {
            PhoneMotion.resolve(reduceMotion: reduceMotion).animation(Motion.state)
        }
    #endif

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let current = item {
                    UndoBanner(
                        item: current,
                        onPress: {
                            #if os(macOS)
                                item = nil
                                current.perform()
                            #else
                                // The list's removal and the restored row animate in this
                                // transaction, so the row returns to where it was.
                                withAnimation(restoreMotion) {
                                    item = nil
                                    current.perform()
                                }
                            #endif
                        }
                    )
                    .padding(.horizontal, 16)
                    #if os(macOS)
                        // Lifted clear of the column's last row and the window's corner.
                        .padding(.bottom, 16)
                    #else
                        .padding(.bottom, spacing.stackGap)
                    #endif
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    // A newer item is a new banner, so it transitions in rather than
                    // rewording the one on screen.
                    .id(current.id)
                }
            }
            #if os(macOS)
                // The Mac animates nothing under Reduce Motion; iOS keeps the cross-fade.
                .animation(reduceMotion ? nil : .default, value: item?.id)
            #else
                .animation(.default, value: item?.id)
            #endif
            // Every item is announced, including one that replaces another on screen.
            .onChange(of: item?.id, initial: true) {
                guard let item else { return }
                // High priority, so the screen change or button press behind it does not cut it off.
                var message = AttributedString(item.message)
                message.accessibilitySpeechAnnouncementPriority = .high
                AccessibilityNotification.Announcement(message).post()
            }
            .task(id: item?.id) {
                guard timesOut, let shown = item?.id else { return }
                try? await Task.sleep(for: UndoBanner.timeout(voiceOver: voiceOver))
                if !Task.isCancelled, item?.id == shown { item = nil }
            }
    }
}

#Preview("Undo banner") {
    @Previewable @State var item: UndoBannerItem? = UndoBannerItem(message: "Archived 3 tunes") {}
    Color.clear
        .frame(width: 390, height: 200)
        .undoBanner($item)
}
