import SwiftUI

/// A player tool as an icon on a gray circle with a caption under it. Use it for a tool that
/// opens a panel, so the caption can say what the tool is set to without color alone.
///
/// `state` comes from ``ToolCaption``: a changed tool takes the accent, and a tool whose loop is
/// repeating takes that loop's color. `name` is what VoiceOver reads.
package struct ToolButton: View {
    package let systemImage: String
    package let name: String
    package let caption: String
    package let state: ToolCaptionResult.State
    package let isPressed: Bool
    package let action: () -> Void

    package init(
        systemImage: String, name: String, caption: String, state: ToolCaptionResult.State = .default,
        isPressed: Bool = false, action: @escaping () -> Void
    ) {
        self.systemImage = systemImage
        self.name = name
        self.caption = caption
        self.state = state
        self.isPressed = isPressed
        self.action = action
    }

    package var body: some View {
        Button(action: action) {
            ToolButtonFace(caption: caption, state: state, isOpen: isPressed) {
                Image(systemName: systemImage)
            }
        }
        #if os(macOS)
            // The system focus effect is off, so the face draws the Mac's own ring.
            .buttonStyle(MacFocusEffectOff(ToolButtonPressStyle()))
        #else
            .buttonStyle(ToolButtonPressStyle())
        #endif
        .accessibilityLabel(name)
        // The caption only when it says more than the name, such as `75%` or a loop's name.
        .accessibilityValue(caption == name ? "" : caption)
        .accessibilityAddTraits(isPressed ? .isSelected : [])
    }
}

/// Where a tool button's caption may break, so that it never breaks inside a word.
enum ToolCaptionLines {
    /// `caption` as two lines split at the space that leaves the longer line shortest, or nil for
    /// a single word, which shrinks to fit rather than wrap.
    static func twoLines(_ caption: String) -> String? {
        let words = caption.split(separator: " ")
        guard words.count > 1 else { return nil }
        let split = (1..<words.count).min { longerLine(words, splitAt: $0) < longerLine(words, splitAt: $1) } ?? 1
        return words[..<split].joined(separator: " ") + "\n" + words[split...].joined(separator: " ")
    }

    private static func longerLine(_ words: [Substring], splitAt split: Int) -> Int {
        max(words[..<split].joined(separator: " ").count, words[split...].joined(separator: " ").count)
    }
}

/// Dims the face only for the moment of a tap. A tool held pressed, such as one whose popover is
/// open, keeps its full tone so it never reads as disabled. On the Mac it rings the face while
/// the button holds keyboard focus.
private struct ToolButtonPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        ToolButtonPressLabel(configuration: configuration)
    }
}

private struct ToolButtonPressLabel: View {
    let configuration: ButtonStyle.Configuration

    #if os(macOS)
        @Environment(\.macButtonFocused) private var isFocused
        @Environment(\.macPreviewFocused) private var previewFocused
    #endif

    var body: some View {
        configuration.label
            .pressDim(configuration.isPressed)
            #if os(macOS)
                .macFocusRing(isFocused || previewFocused, cornerRadius: MacControl.radius)
            #endif
    }
}

/// The drawing of a tool button: the glyph on its circle with the caption below. Shared by the
/// button and the AirPlay tool, whose system picker takes the touches itself. Open wins over
/// every state, so one open tool reads the same whatever it is set to.
struct ToolButtonFace<Glyph: View>: View {
    let caption: String
    let state: ToolCaptionResult.State
    let isOpen: Bool
    @ViewBuilder let glyph: Glyph

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(spacing: 4) {
            glyph
                .font(.platform(.body, mac: .body).weight(.semibold))
                // The circle keeps its size, so the glyph stops growing before it fills it.
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundStyle(glyphStyle)
                .frame(width: minimumTapTarget, height: minimumTapTarget)
                .background(circleFill, in: .circle)
                .overlay {
                    // Outside the circle, so the ring never changes the layout.
                    if showsRing {
                        Circle().inset(by: -Self.ringGap)
                            .stroke(Palette.accent, lineWidth: Self.ringWidth)
                    }
                }
            captionText
                .font(.platform(.caption, mac: .secondary))
                .bold(isOpen)
                .foregroundStyle(captionStyle)
        }
        .opacity(isEnabled ? 1 : ControlMetrics.disabledSurfaceOpacity)
        #if os(macOS)
            .frame(width: MacStyle.toolButtonWidth)
            .frame(minHeight: minimumTapTarget)
        #else
            .frame(maxWidth: .infinity, minHeight: minimumTapTarget)
        #endif
        .contentShape(.rect)
        .accessibilityShowsLargeContentViewer()
    }

    /// The caption on one line at full size when it fits; otherwise a single word shrinks onto
    /// one line, and at an accessibility text size a caption of several words takes two lines
    /// broken between words, shrinking within them. A caption never breaks inside a word, since
    /// shrinking keeps every word on its own line.
    @ViewBuilder private var captionText: some View {
        if dynamicTypeSize.isAccessibilitySize, let lines = ToolCaptionLines.twoLines(caption) {
            ViewThatFits(in: .horizontal) {
                Text(caption).lineLimit(1).fixedSize()
                Text(lines).lineLimit(2).multilineTextAlignment(.center).fixedSize()
                Text(lines).lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(Self.minimumScale)
            }
        } else {
            ViewThatFits(in: .horizontal) {
                Text(caption).lineLimit(1).fixedSize()
                Text(caption).lineLimit(1).minimumScaleFactor(Self.minimumScale)
            }
        }
    }

    private static var minimumScale: CGFloat { 0.5 }
    private static var ringWidth: CGFloat { 1.5 }
    private static var ringGap: CGFloat { 3 }

    /// The ring marks an open tool that is away from its default, including a tool whose loop
    /// is repeating.
    var showsRing: Bool { isOpen && state != .default }

    /// The accent, or the loop's color, for a resting tool that is away from its default.
    private var emphasis: Color? {
        switch state {
        case .default: nil
        case .changed: Palette.accent
        case .loop(let color): Palette.loop(color, scheme: colorScheme)
        }
    }

    private var glyphStyle: AnyShapeStyle {
        if isOpen { return AnyShapeStyle(Palette.onAccentFill) }
        return emphasis.map { AnyShapeStyle($0) } ?? .textPrimary
    }

    private var captionStyle: AnyShapeStyle {
        if isOpen { return AnyShapeStyle(Palette.accent) }
        return emphasis.map { AnyShapeStyle($0) } ?? .textSecondary
    }

    private var circleFill: AnyShapeStyle {
        if isOpen { return AnyShapeStyle(Palette.accentFill) }
        switch state {
        case .default: return AnyShapeStyle(.neutralFill)
        case .changed: return AnyShapeStyle(Palette.tint(colorScheme))
        case .loop(let color): return AnyShapeStyle(Palette.loopTint(color, scheme: colorScheme))
        }
    }
}
