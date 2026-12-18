import SwiftUI

/// What a chip holds and how it reads.
package enum ChipKind: Equatable {
    /// One of several values: the accent fill when chosen, the neutral fill at rest.
    case choice(isChosen: Bool)
    /// Opens a menu of values, with a chevron: the tint once a value is set.
    case menu(isSet: Bool)
    /// A set filter that removes itself when pressed, with an x.
    case removable
    /// A value that keeps its own color, or the neutral fill when it has none.
    case token
    /// A state in a tone: its subtle fill under its own color.
    case tone(Palette.Token)
}

/// The iPhone chip: one capsule for a choice, a menu of values, a removable filter, a token, or
/// a tone state. Compact height with a 44pt target, subheadline medium, tabular digits. A chip
/// holds a value; an action is a button. On the Mac every kind draws the Mac chip.
package struct Chip<Label: View>: View {
    package typealias Kind = ChipKind

    /// A removable chip's own remove button, beside the press on its value.
    package struct Removal {
        /// The button's accessible name, such as "Remove" and the value.
        let label: String
        let action: () -> Void
    }

    private let kind: Kind
    private let color: Color?
    private let labelColor: Color?
    private let ring: Color?
    private var removal: Removal?
    private var isSelected = false
    private var valueHint: String?
    private let action: () -> Void
    private let label: Label

    #if !os(macOS)
        @Environment(\.spacing) private var spacing
    #endif

    /// - Parameters:
    ///   - color: A fill in place of the kind's own.
    ///   - labelColor: A label color in place of the kind's own.
    ///   - ring: A ring around the capsule in this color, such as a chosen value that keeps a light
    ///     fill.
    package init(
        _ kind: Kind, color: Color? = nil, labelColor: Color? = nil, ring: Color? = nil,
        action: @escaping () -> Void, @ViewBuilder label: () -> Label
    ) {
        self.kind = kind
        self.color = color
        self.labelColor = labelColor
        self.ring = ring
        self.action = action
        self.label = label()
    }

    package var body: some View {
        if let removal {
            removableBody(removal)
        } else {
            buttonBody
        }
    }

    /// One button: the press acts on the whole chip.
    @ViewBuilder private var buttonBody: some View {
        #if os(macOS)
            Button(action: action) {
                MacChipContent(kind: kind) { label }
            }
            .buttonStyle(
                MacChipStyle(
                    state: kind.macState, hue: color ?? kind.macHue, hueText: labelColor ?? kind.macHueText,
                    ring: ring, size: .standalone)
            )
            .accessibilityAddTraits(kind == .choice(isChosen: true) ? .isSelected : [])
        #else
            Button(action: action) { label }
                .buttonStyle(ChipButtonStyle(kind: kind, color: color, labelColor: labelColor, ring: ring))
                .accessibilityAddTraits(kind == .choice(isChosen: true) ? .isSelected : [])
        #endif
    }

    /// Two buttons on one removable capsule: the value, which runs `action`, and the x, which
    /// removes it. Never one inside the other, so each keeps its own press and accessible name.
    @ViewBuilder private func removableBody(_ removal: Removal) -> some View {
        // The value is often a name the musician gave.
        let value = Button(action: action) { label }
            .buttonStyle(.labelOnly)
            .contentMask()
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityHint(valueHint ?? "")
        let remove = Button(action: removal.action) {
            Image(systemName: "xmark")
        }
        .buttonStyle(.labelOnly)
        .accessibilityLabel(removal.label)
        #if os(macOS)
            // A long value truncates at its tail inside a narrow popover, never past it.
            HStack(spacing: 4) {
                value.lineLimit(1).truncationMode(.tail)
                remove.font(.system(size: 8, weight: .bold)).fixedSize()
            }
            .fixedSize(horizontal: false, vertical: true)
            .macChip(state: .set, ring: ring, size: .standalone)
        #else
            // The face's padding and tap outset take no press of their own, so each button
            // reaches over them. The x also reaches into the value's end, which makes it a full
            // tap target wide, since a missed x opens Rename.
            let sideInset = spacing(chipSideInset)
            let removeWidth = minimumTapTarget / 2
            ChipFace(kind: kind, color: color, labelColor: labelColor, ring: ring, isCompact: false, drawsRemove: false)
            {
                HStack(spacing: 0) {
                    value
                        .hitOutset(.leading, by: sideInset)
                        .tapTarget()
                    remove
                        .font(.caption.weight(.semibold))
                        .frame(minWidth: removeWidth)
                        .hitOutset(.trailing, by: sideInset)
                        .hitOutset(.leading, by: max(0, minimumTapTarget - removeWidth - sideInset))
                        .tapTarget()
                }
            }
        #endif
    }
}

extension Chip where Label == Text {
    /// A removable chip whose value is a button of its own, such as a name that opens Rename,
    /// and whose x removes it. `isSelected` rings the capsule, as the one a Backspace will remove.
    /// `valueHint` tells VoiceOver what pressing the value does.
    package init(
        removable title: String, isSelected: Bool, removeLabel: String, valueHint: String? = nil,
        onRemove: @escaping () -> Void, action: @escaping () -> Void
    ) {
        self.init(.removable, ring: isSelected ? Palette.accent : nil, action: action) {
            Text(title)
        }
        self.removal = Removal(label: removeLabel, action: onRemove)
        self.isSelected = isSelected
        self.valueHint = valueHint
    }
}

#if os(macOS)
    extension ChipKind {
        fileprivate var macState: MacChipState {
            switch self {
            case .choice(let isChosen): isChosen ? .chosen : .rest
            case .menu(let isSet): isSet ? .set : .rest
            case .removable: .set
            case .token, .tone: .rest
            }
        }

        /// A tone's subtle fill, which the chip takes as its hue; nil for every other kind.
        fileprivate var macHue: Color? {
            if case .tone(let token) = self { Palette.subtle(token) } else { nil }
        }

        /// A tone's own color for its label; nil for every other kind.
        fileprivate var macHueText: Color? {
            if case .tone(let token) = self { Palette.color(token) } else { nil }
        }
    }

    /// A Mac chip's label: the value, then the chevron a menu chip opens with or the x a removable
    /// one takes.
    private struct MacChipContent<Label: View>: View {
        let kind: ChipKind
        @ViewBuilder let label: Label

        var body: some View {
            HStack(spacing: 4) {
                label.lineLimit(1)
                if case .menu = kind {
                    Image(systemName: "chevron.down")
                        .font(PageStyle.pullDownChevron)
                        .foregroundStyle(Palette.textSecondary)
                        .accessibilityHidden(true)
                }
                if kind == .removable {
                    Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                }
            }
            .fixedSize()
        }
    }
#endif

/// A menu chip that opens a menu of choices rather than acting: the chip's look with its chevron,
/// in the tint once `isSet`. On the Mac a filter draws the Mac chip with its chevron, and a menu
/// of more choices beside a row of chips draws the Mac pull-down.
package struct ChipMenu<Items: View, Label: View>: View {
    /// What the menu holds.
    package enum Purpose {
        /// A filter's values.
        case filter
        /// The choices a row of chips leaves out.
        case moreChoices
    }

    private let isSet: Bool
    private let purpose: Purpose
    private let items: Items
    private let label: Label

    #if !os(macOS)
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    #endif

    package init(
        isSet: Bool, purpose: Purpose = .filter, @ViewBuilder items: () -> Items, @ViewBuilder label: () -> Label
    ) {
        self.isSet = isSet
        self.purpose = purpose
        self.items = items()
        self.label = label()
    }

    package var body: some View {
        let kind = ChipKind.menu(isSet: isSet)
        #if os(macOS)
            switch purpose {
            case .filter:
                MacPopUpMenu(style: MacMenuChipStyle(state: kind.macState, size: .standalone)) {
                    items
                } label: {
                    MacChipContent(kind: kind) { label }
                }
                .fixedSize()
            case .moreChoices:
                MacPopUpMenu(style: MacPopUpStyle(size: .small, kind: .actions)) {
                    items
                } label: {
                    label
                }
                .fixedSize()
            }
        #else
            Menu {
                items
            } label: {
                label
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(ChipButtonStyle(kind: kind, color: nil, labelColor: nil, ring: nil))
            // Left free to narrow at the sizes where the label wraps.
            .fixedSize(horizontal: !dynamicTypeSize.isAccessibilitySize, vertical: true)
        #endif
    }
}

extension Chip where Label == Text {
    package init(
        _ title: String, kind: Kind, color: Color? = nil, labelColor: Color? = nil, action: @escaping () -> Void
    ) {
        self.init(kind, color: color, labelColor: labelColor, action: action) { Text(title) }
    }
}

/// A chip's look without its button, for a chip inside a `Menu`, a `Button`, or a navigation link
/// of its own, or one that only reports a value. A removable kind draws without its x, for a value
/// shown where only its editor removes it. `isCompact` sizes it for a line of row metadata,
/// with no tap target. `systemImage` leads the value in a secondary glyph, as a list token's
/// glyph does. Its text is masked, since a chip's value is often a name the musician gave.
package struct ChipLabel: View {
    package let text: String
    package let kind: ChipKind
    package let color: Color?
    package let labelColor: Color?
    package let isCompact: Bool
    package let systemImage: String?

    package init(
        _ text: String, kind: ChipKind, color: Color? = nil, labelColor: Color? = nil, isCompact: Bool = false,
        systemImage: String? = nil
    ) {
        self.text = text
        self.kind = kind
        self.color = color
        self.labelColor = labelColor
        self.isCompact = isCompact
        self.systemImage = systemImage
    }

    package var body: some View {
        #if os(macOS)
            macChip
        #else
            ChipFace(
                kind: kind, color: color, labelColor: labelColor, isCompact: isCompact, drawsRemove: false,
                tabularDigits: systemImage == nil
            ) { content }
        #endif
    }

    #if os(macOS)
        private var macState: MacChipState {
            switch kind {
            case .choice(isChosen: true): .chosen
            case .removable: .set
            default: .rest
            }
        }

        private var macChip: some View {
            // A token's name truncates in a narrow column, as a Mac list token always has.
            content
                .fixedSize(horizontal: systemImage == nil, vertical: systemImage == nil)
                .macChip(
                    state: macState, hue: color ?? kind.macHue,
                    hueText: labelColor ?? kind.macHueText,
                    size: isCompact ? .row : .standalone,
                    minWidth: isCompact ? MacChip.minRowWidth : nil)
        }
    #endif

    @ViewBuilder private var content: some View {
        if let systemImage {
            // A glyph marks a name, not a number to compare, so its digits stay proportional.
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(PageStyle.secondary)
                    .foregroundStyle(.textSecondary)
                #if os(macOS)
                    // The Mac chip's height is fixed, so its own one-line limit must reach the name.
                    Text(text).contentMask()
                #else
                    // Past the chip's limit the capsule's round ends would leave letters outside the fill.
                    Text(text).contentMask().chipLineLimit(.person)
                #endif
            }
        } else {
            #if os(macOS)
                Text(text).contentMask().monospacedDigit()
            #else
                Text(text).contentMask()
            #endif
        }
    }
}

#if !os(macOS)
    /// The space between a full-size chip's label and each end of its capsule, at the default
    /// text size.
    private let chipSideInset: CGFloat = 14

    private struct ChipButtonStyle: ButtonStyle {
        let kind: ChipKind
        let color: Color?
        let labelColor: Color?
        let ring: Color?

        func makeBody(configuration: Configuration) -> some View {
            ChipFace(kind: kind, color: color, labelColor: labelColor, ring: ring, isCompact: false) {
                configuration.label
            }
            .pressDim(configuration.isPressed)
            .libraryHover(.capsule)
        }
    }

    /// A compact chip sits in a line of row metadata and never acts, so it keeps its look when
    /// disabled around it and skips the disabled look's reads and animation.
    private struct ChipFace<Content: View>: View {
        let kind: ChipKind
        let color: Color?
        let labelColor: Color?
        var ring: Color?
        let isCompact: Bool
        /// Whether a removable chip draws its x, which a chip with a remove button of its own or
        /// a label that removes nothing leaves out.
        var drawsRemove = true
        var tabularDigits = true
        @ViewBuilder let content: Content

        var body: some View {
            if isCompact {
                face(disabled: false).phoneAnimation(Motion.state, value: kind)
            } else {
                InteractiveChipFace(kind: kind) { disabled in face(disabled: disabled) }
            }
        }

        private func face(disabled: Bool) -> ChipFaceBody<Content> {
            ChipFaceBody(
                kind: kind, color: color, labelColor: labelColor, ring: ring, isCompact: isCompact,
                disabled: disabled, drawsRemove: drawsRemove, tabularDigits: tabularDigits, content: content)
        }
    }

    private struct InteractiveChipFace<Face: View>: View {
        let kind: ChipKind
        @ViewBuilder let face: (_ disabled: Bool) -> Face

        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            let disabled = !isEnabled
            face(disabled)
                .disabledCapsuleRing(disabled)
                .phoneAnimation(Motion.state, value: kind)
                .phoneAnimation(Motion.state, value: disabled)
                .tapTarget()
        }
    }

    private struct ChipFaceBody<Content: View>: View {
        let kind: ChipKind
        let color: Color?
        let labelColor: Color?
        let ring: Color?
        let isCompact: Bool
        let disabled: Bool
        let drawsRemove: Bool
        let tabularDigits: Bool
        let content: Content

        @Environment(\.colorScheme) private var colorScheme
        @Environment(\.spacing) private var spacing
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize
        @ScaledMetric(relativeTo: .footnote) private var compactHeight: CGFloat = 22

        private var wraps: Bool { dynamicTypeSize.isAccessibilitySize && !isCompact }

        private var isMenu: Bool {
            if case .menu = kind { true } else { false }
        }

        var body: some View {
            HStack(spacing: spacing(6)) {
                // A long value wraps at the accessibility sizes rather than truncating or running
                // past the column. A compact chip sits in a line of row metadata and stays on one
                // line.
                content
                    .lineLimit(wraps ? nil : 1)
                    .fixedSize(horizontal: isCompact || (kind != .removable && !wraps), vertical: !isCompact)
                if case .menu = kind {
                    Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                }
                if kind == .removable && drawsRemove {
                    Image(systemName: "xmark").font(.caption.weight(.semibold))
                }
            }
            .font(isCompact ? .footnote.weight(.medium) : .subheadline.weight(.medium))
            .tabularDigits(tabularDigits)
            .foregroundStyle(disabled ? Palette.onDisabled : text)
            .padding(.leading, spacing(isCompact ? 8 : chipSideInset))
            // A menu's chevron sits at the capsule's widest point, so where the value wraps it can go
            // nearer the edge and leave a long word more room.
            .padding(.trailing, spacing(isCompact ? 8 : wraps && isMenu ? 6 : chipSideInset))
            .padding(.vertical, isCompact ? 0 : spacing.chipVertical)
            .frame(minHeight: isCompact ? compactHeight : nil)
            .background(disabled ? AnyShapeStyle(.clear) : fill, in: .capsule)
            .overlay {
                if let ring, !disabled {
                    Capsule().strokeBorder(ring, lineWidth: ControlMetrics.chipRingWidth)
                }
            }
        }

        private var fill: AnyShapeStyle {
            if let color { return AnyShapeStyle(color) }
            switch kind {
            case .choice(let isChosen):
                return isChosen ? AnyShapeStyle(Palette.accentFill) : AnyShapeStyle(.neutralFill)
            case .menu(let isSet): return isSet ? AnyShapeStyle(Palette.tint(colorScheme)) : AnyShapeStyle(.neutralFill)
            case .removable: return AnyShapeStyle(Palette.tint(colorScheme))
            case .token: return AnyShapeStyle(.neutralFill)
            case .tone(let token): return AnyShapeStyle(Palette.subtle(token))
            }
        }

        private var text: Color {
            if let labelColor { return labelColor }
            switch kind {
            case .choice(let isChosen): return isChosen ? Palette.onAccentFill : Palette.textPrimary
            case .menu(let isSet): return isSet ? Palette.onTint(colorScheme) : Palette.textPrimary
            case .removable: return Palette.onTint(colorScheme)
            case .token: return Palette.textPrimary
            case .tone(let token): return Palette.color(token)
            }
        }
    }
    extension View {
        @ViewBuilder fileprivate func tabularDigits(_ isOn: Bool) -> some View {
            if isOn { monospacedDigit() } else { self }
        }
    }
#endif

#Preview("Chips") {
    VStack(alignment: .leading, spacing: 12) {
        HStack {
            Chip("50%", kind: .choice(isChosen: false)) {}
            Chip("75%", kind: .choice(isChosen: true)) {}
            Chip("100%", kind: .choice(isChosen: false)) {}
        }
        HStack {
            Chip("Type", kind: .menu(isSet: false)) {}
            Chip("Reel", kind: .menu(isSet: true)) {}
            Chip("Option", kind: .removable) {}
            Chip("Synced", kind: .tone(.statusKnown)) {}
        }
        Chip("Disabled", kind: .token) {}.disabled(true)
    }
    .padding()
}
