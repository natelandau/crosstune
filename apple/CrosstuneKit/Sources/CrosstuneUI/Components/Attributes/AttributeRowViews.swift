import CrosstuneDesign
import SwiftUI

/// Where a page's attributes sit: a column beside the content, or a card in the content's flow.
enum AttributesLayout: Hashable, Sendable {
    case column
    case card

    /// How far a row's text sits from the attributes' leading edge, for content that lines up
    /// with it.
    var textInset: CGFloat {
        self == .column ? Self.columnRowMargin + Self.columnRowPadding : PageStyle.attributesCardInset
    }

    fileprivate static let columnRowMargin: CGFloat = 8
    fileprivate static let columnRowPadding: CGFloat = 8
}

/// How an attribute row sets its label and value: the label over the value, or the value at the
/// trailing edge beside the label.
enum AttributeRowArrangement: Equatable, Sendable {
    case stacked
    case beside

    /// An accessibility text size stacks every row, since a label and value side by side would
    /// each wrap to a few words a line.
    nonisolated static func arrangement(
        _ widthArrangement: AttributeRowArrangement, accessibilitySize: Bool
    ) -> AttributeRowArrangement {
        accessibilitySize ? .stacked : widthArrangement
    }
}

/// A web address a row opens from a button of its own at the row's end.
struct AttributeRowLink: Hashable, Sendable {
    let url: URL
    /// The button's accessible name, such as "Open" and the source.
    let label: String
}

/// One row of an attributes column or card.
struct AttributeColumnRow<ID: Hashable>: Hashable, Identifiable {
    let id: ID
    let label: String
    /// Nil when the attribute holds no value, so the row shows the column's empty text.
    let text: String?
    /// The names of a list of names, shown as capsules in place of `text`. Nil for any other
    /// attribute.
    var names: [String]? = nil
    var link: AttributeRowLink? = nil
    /// The value as a screen reader should say it, where it differs from `text`, such as a key's
    /// flat in words.
    var spokenText: String? = nil
    /// A key, shown as its pill in place of `text`, which stays the value a screen reader hears.
    var keyPill: KeyModeText? = nil

    /// True while the attribute holds no value.
    var isEmpty: Bool {
        names.map(\.isEmpty) ?? (text == nil)
    }

    /// The row's value, or `emptyText` while the attribute holds none.
    func value(emptyText: String) -> String {
        if let names { return names.isEmpty ? emptyText : names.joined(separator: ", ") }
        return text ?? emptyText
    }

    func accessibilityLabel(emptyText: String) -> String {
        "\(label), \(spokenText ?? value(emptyText: emptyText))"
    }
}

extension AttributeColumnRow: Sendable where ID: Sendable {}

/// A row's button, which opens its editor. Attach the editor to it, so a popover points at the row.
struct AttributeRowButton<ID: Hashable>: View {
    let row: AttributeColumnRow<ID>
    let layout: AttributesLayout
    let arrangement: AttributeRowArrangement
    let emptyText: String
    /// Ends the row with a chevron, for a row that opens somewhere else.
    var showsChevron = false
    let action: () -> Void

    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(spacing: 0) {
            Button(action: action) {
                AttributeRowLabel(
                    row: row, layout: layout, arrangement: arrangement, emptyText: emptyText,
                    showsChevron: showsChevron)
            }
            .attributeRowButton(column: layout == .column)
            .accessibilityLabel(row.accessibilityLabel(emptyText: emptyText))
            // A sibling of the row's button, never inside it, so each keeps its own press and
            // accessible name.
            if let link = row.link {
                Button {
                    openURL(link.url)
                } label: {
                    Image(systemName: "arrow.up.right.square")
                }
                .buttonStyle(.icon)
                .accessibilityLabel(link.label)
                .help(link.label)
            }
        }
    }
}

/// A row's face for a row that opens a menu: the row's label and value at its insets, the whole
/// row taking the tap. Put it in a ``LabelMenu`` with ``View/attributeRowMargin(column:)``.
struct AttributeRowLabel<ID: Hashable>: View {
    let row: AttributeColumnRow<ID>
    let layout: AttributesLayout
    let arrangement: AttributeRowArrangement
    let emptyText: String
    var showsChevron = false

    var body: some View {
        HStack(spacing: 8) {
            AttributeRowContent(row: row, layout: layout, arrangement: arrangement, emptyText: emptyText)
            if showsChevron {
                Image(systemName: "chevron.right")
                    .imageScale(.small)
                    .foregroundStyle(.textSecondary)
                    .accessibilityHidden(true)
            }
        }
        .attributeRowInsets(column: layout == .column)
        .contentShape(.rect)
    }
}

/// A row's label and value: in the column as ``AttributeColumnRowText`` sets them, on the card
/// the label leading and the value trailing on one line, or the label over the value, each
/// wrapping, when `arrangement` stacks them or the one line has no room for both. Names with no
/// room on one line wrap beside the label, as long as each name fits there whole.
private struct AttributeRowContent<ID: Hashable>: View {
    let row: AttributeColumnRow<ID>
    let layout: AttributesLayout
    let arrangement: AttributeRowArrangement
    let emptyText: String

    var body: some View {
        if layout == .column {
            AttributeColumnRowText(row: row, arrangement: arrangement, emptyText: emptyText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 6)
        } else if arrangement == .stacked {
            stacked
        } else {
            // A label and value too long for one line stack rather than cut the value.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    Text(row.label)
                    Spacer(minLength: 0)
                    // The row shows only where this fits whole, and an offer of less would wrap names.
                    value.fixedSize(horizontal: true, vertical: false)
                }
                .lineLimit(1)
                if let names = row.names, names.count > 1 {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(row.label)
                            .layoutPriority(1)
                        Spacer(minLength: 0)
                        NameChips(names: names, alignment: .trailing, wrapsAtIdealWidth: true)
                    }
                    .padding(.vertical, 6)
                }
                stacked
            }
        }
    }

    private var stacked: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(row.label)
            value
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 6)
    }

    private var value: some View {
        AttributeRowValue(row: row, emptyText: emptyText)
    }
}

/// A row's value: its names as capsules, its key as a pill, or its text. Every layout shows its
/// value through this, so a kind of value looks the same in each.
private struct AttributeRowValue<ID: Hashable>: View {
    let row: AttributeColumnRow<ID>
    let emptyText: String
    /// Sets text as the attributes column does: medium, matching the web client's attribute values,
    /// so a set value reads over its label.
    var column = false

    var body: some View {
        if let names = row.names, !names.isEmpty {
            NameChips(names: names)
        } else if let key = row.keyPill {
            KeyPill(key.key, suffix: key.suffix)
                .contentMask()
        } else {
            Text(row.value(emptyText: emptyText))
                .contentMask()
                .fontWeight(column && !row.isEmpty ? .medium : nil)
                .foregroundStyle(row.isEmpty ? .textSecondary : AnyShapeStyle(.textPrimary))
        }
    }
}

/// Rows on one rounded card, a hairline between each and the next: on the surface fill, or
/// `outlined` on the page background, for rows that are not a place to type. Each hairline starts
/// `separatorInset` from the card's leading edge. With a `scrollHeight`, rows past that height
/// scroll inside the card, whose edges stay in view.
struct AttributesGroup<Content: View>: View {
    var outlined = false
    var separatorInset = PageStyle.attributesCardInset
    var scrollHeight: CGFloat?
    @ViewBuilder let content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: PageStyle.attributesCardRadius)
        Group {
            if let scrollHeight {
                ScrollView { rows }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(maxHeight: scrollHeight)
            } else {
                rows
            }
        }
        .background(outlined ? AnyShapeStyle(.clear) : AnyShapeStyle(Palette.surface), in: shape)
        .overlay {
            if outlined { shape.strokeBorder(Palette.borderStrong, lineWidth: 1) }
        }
        .clipShape(shape)
    }

    private var rows: some View {
        Group(subviews: content) { subviews in
            VStack(spacing: 0) {
                ForEach(subviews) { subview in
                    if subview.id != subviews.first?.id {
                        Rectangle()
                            .fill(Palette.border)
                            .frame(height: 1)
                            .padding(.leading, separatorInset)
                    }
                    subview
                }
            }
        }
    }
}

/// A row's label and value in the attributes column: the label over the value, or the value at the
/// trailing edge beside it. One layout that changes in place, so the rows keep their identity as
/// the column's width crosses the switch.
private struct AttributeColumnRowText<ID: Hashable>: View {
    let row: AttributeColumnRow<ID>
    let arrangement: AttributeRowArrangement
    let emptyText: String

    var body: some View {
        let stacked = arrangement == .stacked
        let layout =
            stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 1))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        layout {
            Text(row.label)
                .font(stacked ? .platform(.caption) : PageStyle.secondary)
                .foregroundStyle(.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            AttributeRowValue(row: row, emptyText: emptyText, column: true)
                .monospacedDigit()
                .multilineTextAlignment(stacked ? .leading : .trailing)
        }
    }
}

extension View {
    /// An attribute row's insets and height. A column row is inset, so the tint a press draws
    /// reads as a rounded shape on the open page background; a card row fills the card's width.
    func attributeRowInsets(column: Bool) -> some View {
        padding(.horizontal, column ? AttributesLayout.columnRowPadding : PageStyle.attributesCardInset)
            .frame(maxWidth: .infinity, minHeight: PageStyle.attributeRowHeight, alignment: .leading)
    }

    /// The margin around a column row, outside its tint.
    func attributeRowMargin(column: Bool) -> some View {
        padding(.horizontal, column ? AttributesLayout.columnRowMargin : 0)
    }

    /// A row that opens something: its insets, the row highlight, and its margin.
    func attributeRowButton(column: Bool) -> some View {
        buttonStyle(.rowHighlight(radius: column ? PageStyle.attributeRowRadius : 0))
            .attributeRowMargin(column: column)
    }
}
