import CrosstuneAnalytics
import CrosstuneDesign
import SwiftUI

/// The recordings' filters: Source, Players, Key, and each played instrument's tuning, each Any,
/// the values the recordings hold, then Not Set. A choice applies at once; Reset returns every
/// filter to Any; Done closes the sheet.
struct RecordingsFilterSheet: View {
    let model: RecordingsModel

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        #if os(macOS)
            // Every choice applies at once, so Escape closes it as Done does.
            MacSheet(
                title: CatalogFilterSheet.title, size: .fitted(.short), cancel: nil,
                primary: .init(CatalogFilterSheet.done) { dismiss() }, escape: { dismiss() }
            ) {
                Button(CatalogFilterSheet.reset) { Task { await model.resetFilters() } }
                    .buttonStyle(.macPlain)
                    .disabled(model.filterCount == 0)
            } content: {
                MacFormSection {
                    pickers
                }
            }
            .partHeightSheet()
        #else
            NavigationStack {
                GroupedForm {
                    Section {
                        pickers
                    }
                }
                .navigationTitle(CatalogFilterSheet.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: Self.resetPlacement) {
                        Button(CatalogFilterSheet.reset) {
                            Task { await model.resetFilters() }
                        }
                        .disabled(model.filterCount == 0)
                    }
                    ConfirmToolbarItem {
                        Button(CatalogFilterSheet.done) { dismiss() }
                    }
                }
            }
            .partHeightSheet()
        #endif
    }

    private var pickers: some View {
        ForEach(model.filterFields, id: \.self) { field in
            picker(field)
        }
    }

    @ViewBuilder private func picker(_ field: RecordingsFilterField) -> some View {
        let (options, selected) = model.filterChoices.options(for: field, picked: model.filters[field])
        let selection = Binding {
            selected
        } set: { next in
            Task { await model.setFilter(field, to: next) }
        }
        #if os(macOS)
            MacPopUp(
                field.label(played: model.instruments), selection: selection, options: options,
                label: RecordingFilterChoices.label,
                spokenLabel: { RecordingFilterChoices.spokenLabel($0, field: field) }, isSet: selected != .any)
        #else
            Picker(field.label(played: model.instruments), selection: selection) {
                ForEach(options, id: \.self) { option in
                    Text(RecordingFilterChoices.label(option))
                        .contentMask()
                        .accessibilityLabel(RecordingFilterChoices.spokenLabel(option, field: field))
                        .tag(option)
                }
            }
        #endif
    }

    #if os(iOS)
        private static var resetPlacement: ToolbarItemPlacement { .topBarLeading }
    #endif
}

/// Each set filter as a removable capsule, the recordings list's first row while one is set.
struct RecordingsFilterBar: View {
    let filters: RecordingsFilters
    /// The instruments the musician plays, for a tuning capsule's name.
    let played: Set<String>
    let onRemove: (RecordingsFilterField) -> Void

    var body: some View {
        RecordingsFilterCapsules(filters: filters, played: played, onRemove: onRemove)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The iPhone recordings list's first row while a filter is set: each set filter as a removable
/// token. The bar's Filters button opens the sheet.
struct RecordingsFilterRow: View {
    let filters: RecordingsFilters
    /// The instruments the musician plays, for a tuning capsule's name.
    let played: Set<String>
    let onRemove: (RecordingsFilterField) -> Void

    var body: some View {
        RecordingsFilterCapsules(filters: filters, played: played, onRemove: onRemove)
            .phoneTransition(RemoveFilterCapsule.insertion)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One removable capsule per set filter, in the sheet's order, wrapping onto more lines when
/// they do not fit.
private struct RecordingsFilterCapsules: View {
    let filters: RecordingsFilters
    /// The instruments the musician plays, for a tuning capsule's name.
    let played: Set<String>
    let onRemove: (RecordingsFilterField) -> Void

    var body: some View {
        FlowLayout(spacing: 6, lineSpacing: 6) {
            ForEach(filters.tokens(played: played), id: \.field) { token in
                RemoveFilterCapsule(label: token.label, spokenLabel: token.spokenLabel, author: token.author) {
                    onRemove(token.field)
                }
            }
        }
    }
}
