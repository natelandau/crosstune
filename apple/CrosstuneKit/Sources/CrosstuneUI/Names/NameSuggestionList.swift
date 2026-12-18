import CrosstuneAnalytics
import CrosstuneDesign
import SwiftUI

/// The names under the name editor's field: the names used before, every name, or the matches
/// for the typed text, each a press that adds it. A view of its own, so the names are folded and
/// sorted again only when the model's text, index, or Show All, or the list, changes.
struct NameSuggestionList: View {
    let model: NameListEditorModel
    @Binding var names: [String]
    #if os(iOS)
        let focusHold: NameFieldFocusHold
        /// Where the list ends on screen, or nil while it is not shown.
        @Binding var bottom: CGFloat?
    #endif

    @Environment(\.spacing) private var spacing
    /// The height All Names and the matches scroll in.
    @ScaledMetric(relativeTo: .body) private var scrollHeight = PageStyle.nameSuggestionsMaxHeight

    var body: some View {
        let suggestions = model.suggestions(excluding: names)
        if !suggestions.isEmpty, !model.isFull(names) {
            VStack(alignment: .leading, spacing: spacing(6)) {
                Text(Self.title(suggestions.heading))
                    .font(.platform(.footnote).weight(.semibold))
                    .foregroundStyle(.textSecondary)
                    .accessibilityAddTraits(.isHeader)
                // Used Before is a few names and Show All, which always show whole. Every name,
                // or the matches, can run long, so they scroll inside the outline, each list
                // from its top.
                AttributesGroup(
                    outlined: true,
                    scrollHeight: suggestions.heading == .usedBefore ? nil : scrollHeight
                ) {
                    if let addText = suggestions.addText {
                        row(NamesCopy.addName(addText), systemImage: "plus", isAction: true) {
                            model.pick(addText, names: &names)
                        }
                    }
                    ForEach(suggestions.names, id: \.self) { name in
                        row(name) { model.pick(name, names: &names) }
                    }
                    if let count = suggestions.showAllCount {
                        row(NamesCopy.showAllNames(count), isAction: true) {
                            model.showsAllNames = true
                        }
                    }
                }
                .id(suggestions.heading)
            }
            #if os(iOS)
                .onGeometryChange(for: CGFloat.self) {
                    $0.frame(in: .global).maxY
                } action: {
                    bottom = $0
                }
                .onDisappear { bottom = nil }
            #endif
        }
    }

    /// One suggestion: a name to add, or an action row in the accent, such as Add or Show All. A
    /// press keeps typing in the Name field, as Return does, for the next name.
    private func row(
        _ title: String, systemImage: String? = nil, isAction: Bool = false, action: @escaping () -> Void
    ) -> some View {
        Button {
            #if os(iOS)
                focusHold.hold()
            #endif
            action()
        } label: {
            HStack(spacing: spacing(8)) {
                if let systemImage {
                    Image(systemName: systemImage).accessibilityHidden(true)
                }
                Text(title).contentMask()
            }
            .foregroundStyle(isAction ? AnyShapeStyle(Palette.accent) : AnyShapeStyle(.textPrimary))
            .fontWeight(isAction ? .medium : nil)
            .frame(maxWidth: .infinity, alignment: .leading)
            #if !os(macOS)
                .frame(minHeight: minimumTapTarget)
            #endif
            .padding(.horizontal, PageStyle.attributesCardInset)
            .contentShape(.rect)
        }
        .buttonStyle(.pickRow)
        #if os(iOS)
            // Never a focus stop of its own, so a press leaves focus with the Name field.
            .leavesFocusOnPress()
        #endif
    }

    private static func title(_ heading: NameSuggestions.Heading) -> String {
        switch heading {
        case .usedBefore: NamesCopy.usedBefore
        case .allNames: NamesCopy.allNames
        case .matches: NamesCopy.matches
        }
    }
}
