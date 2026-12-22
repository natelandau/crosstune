import SwiftUI

/// A property button's face, for a value a page edits in place from a row of buttons under its
/// title: an outlined capsule with what leads the value, or a dashed one with a plus and the
/// property's name while it holds none. No fill, since a fill marks a place to type. The label
/// wraps at large text, and on touch the hit area reaches the minimum target around the compact
/// height. Draw it in a `Button` with `.property`, or in a ``PropertyMenu``.
package struct PropertyButtonFace<Leading: View>: View {
    /// Nil while the property holds no value.
    package let value: String?
    /// The property's name, which the empty button reads.
    package let name: String
    private let leading: Leading

    package init(value: String?, name: String, @ViewBuilder leading: () -> Leading) {
        self.value = value
        self.name = name
        self.leading = leading()
    }

    package var body: some View {
        HStack(spacing: 6) {
            if let value {
                leading
                Text(value)
                    .contentMask()
                    .foregroundStyle(.textPrimary)
            } else {
                // The name says what the button adds; the glyph would read as a second "Add".
                Image(systemName: "plus")
                    .accessibilityHidden(true)
                Text(name)
            }
        }
        .font(PageStyle.propertyButtonFont)
        .foregroundStyle(.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, PageStyle.propertyButtonPadding)
        .padding(.vertical, 4)
        .frame(minHeight: PageStyle.smallControlHeight)
        .overlay {
            Capsule().strokeBorder(Palette.borderStrong, style: outline)
        }
        .contentShape(Capsule())
        #if !os(macOS)
            .tapTarget()
        #endif
    }

    private var outline: StrokeStyle {
        value == nil ? PageStyle.dashedOutline : StrokeStyle(lineWidth: 1)
    }
}

extension PropertyButtonFace where Leading == EmptyView {
    package init(value: String?, name: String) {
        self.init(value: value, name: name) { EmptyView() }
    }
}

/// A property button's press: its face dims while held, and on the Mac takes the keyboard focus
/// ring around its capsule with the system focus effect off.
package struct PropertyButtonStyle: PrimitiveButtonStyle {
    package func makeBody(configuration: Configuration) -> some View {
        #if os(macOS)
            MacFocusEffectOff(LabelLook(ring: .capsule)).makeBody(configuration: configuration)
        #else
            Button(configuration).buttonStyle(LabelLook(ring: .capsule))
        #endif
    }
}

extension PrimitiveButtonStyle where Self == PropertyButtonStyle {
    /// A property button: a ``PropertyButtonFace`` that dims while pressed.
    package static var property: Self { PropertyButtonStyle() }
}

/// A property button that opens a pull-down menu of choices, such as a status, on its face.
package struct PropertyMenu<Items: View, Label: View>: View {
    private let items: Items
    private let label: Label

    #if !os(macOS)
        /// The label's drawn height, which the menu grows around to the minimum target.
        @State private var labelHeight = minimumTapTarget
    #endif

    package init(@ViewBuilder items: () -> Items, @ViewBuilder label: () -> Label) {
        self.items = items()
        self.label = label()
    }

    package var body: some View {
        #if os(macOS)
            LabelMenu(ring: .capsule) {
                items
            } label: {
                label
            }
            .fixedSize()
        #else
            // A menu takes taps only inside its own frame, so a hit shape past the label is
            // ignored. The label grows to the minimum target inside the menu, and the menu gives
            // that room back to the layout, so the face draws at its own height.
            let outset = tapOutset(visibleHeight: labelHeight)
            LabelMenu(ring: .capsule) {
                items
            } label: {
                label
                    .onGeometryChange(for: CGFloat.self) {
                        $0.size.height
                    } action: {
                        labelHeight = $0
                    }
                    .padding(.vertical, outset)
                    .contentShape(.rect)
            }
            // Never fixed in width, so a value wider than the page wraps rather than widening the page.
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, -outset)
        #endif
    }
}

/// A pull-down menu drawn as its label alone, dimmed while pressed, such as a line of accent
/// words in a row. The label keeps its own padding and hit shape on every platform, where a
/// borderless menu on the Mac drops them. On the Mac it takes the keyboard focus ring at the
/// control radius.
package struct LabelMenu<Items: View, Label: View>: View {
    private let ring: LabelRing
    private let items: Items
    private let label: Label

    package init(@ViewBuilder items: () -> Items, @ViewBuilder label: () -> Label) {
        self.init(ring: .rounded, items: items, label: label)
    }

    /// A menu whose keyboard focus ring on the Mac takes `ring`'s shape, such as `.surface` for a
    /// dashed add button.
    package init(ring: LabelRing, @ViewBuilder items: () -> Items, @ViewBuilder label: () -> Label) {
        self.ring = ring
        self.items = items()
        self.label = label()
    }

    package var body: some View {
        #if os(macOS)
            MacPopUpMenu(style: LabelLook(ring: ring)) {
                items
            } label: {
                label
            }
        #else
            Menu {
                items
            } label: {
                label
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(LabelLook(ring: ring))
        #endif
    }
}

/// The shape of a label control's keyboard focus ring on the Mac.
package enum LabelRing: Sendable {
    case capsule
    /// The control radius.
    case rounded
    /// A page surface's radius, such as a dashed add button's.
    case surface
}

extension View {
    /// Draws a button or a pull-down menu as its label alone, dimmed while pressed, with the Mac's
    /// keyboard focus ring in `ring`'s shape. Use it on a control that picks between a button and
    /// a menu itself; a menu alone is a ``LabelMenu``.
    package func labelMenuAppearance(ring: LabelRing) -> some View {
        modifier(LabelMenuAppearance(ring: ring))
    }
}

private struct LabelMenuAppearance: ViewModifier {
    let ring: LabelRing

    func body(content: Content) -> some View {
        content.buttonStyle(LabelButtonStyle(ring: ring)).menuStyle(LabelLookMenuStyle(ring: ring))
            .menuIndicator(.hidden)
    }
}

/// A button drawn as its label, with the system focus effect off on the Mac.
private struct LabelButtonStyle: PrimitiveButtonStyle {
    let ring: LabelRing

    func makeBody(configuration: Configuration) -> some View {
        #if os(macOS)
            MacFocusEffectOff(LabelLook(ring: ring)).makeBody(configuration: configuration)
        #else
            Button(configuration).buttonStyle(LabelLook(ring: ring))
        #endif
    }
}

/// A button menu drawn as its label. On the Mac the label takes the menu's own focus for its ring.
private struct LabelLookMenuStyle: MenuStyle {
    let ring: LabelRing

    func makeBody(configuration: Configuration) -> some View {
        #if os(macOS)
            Menu(configuration)
                .menuStyle(.button)
                .buttonStyle(LabelLook(ring: ring))
                .focusEffectDisabled()
                .macButtonFocus()
        #else
            Menu(configuration)
                .menuStyle(.button)
                .buttonStyle(LabelLook(ring: ring))
        #endif
    }
}

/// A label drawn as it is: dimmed while pressed, and on the Mac ringed while it holds keyboard
/// focus. A menu takes it as is; a button wraps it so the system focus effect is off.
struct LabelLook: ButtonStyle {
    let ring: LabelRing

    func makeBody(configuration: Configuration) -> some View {
        LabelLookBody(configuration: configuration, ring: ring)
    }
}

private struct LabelLookBody: View {
    let configuration: ButtonStyle.Configuration
    let ring: LabelRing

    #if os(macOS)
        @Environment(\.macButtonFocused) private var isFocused
        @Environment(\.macPreviewFocused) private var previewFocused
    #endif

    @ViewBuilder var body: some View {
        let label = configuration.label.pressDim(configuration.isPressed)
        #if os(macOS)
            switch ring {
            case .capsule: label.macFocusRing(isFocused || previewFocused, shape: Capsule())
            case .rounded: label.macFocusRing(isFocused || previewFocused, cornerRadius: MacControl.radius)
            case .surface: label.macFocusRing(isFocused || previewFocused, cornerRadius: PageStyle.surfaceRadius)
            }
        #else
            label
        #endif
    }
}

/// A status's dot beside its word: filled in its status color, or a ring for want to learn. The
/// word carries the status too, so color is never the only sign.
package struct StatusDot: View {
    private let status: String

    package init(_ status: String) {
        self.status = status
    }

    package var body: some View {
        let size = PageStyle.statusDotSize
        Group {
            switch StatusStyle.dot(status) {
            case .filled(let color):
                Circle().fill(color)
            case .ring:
                Circle().strokeBorder(StatusGlyphStyle(status: status), lineWidth: 1.5)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
