import CrosstuneDesign
import SwiftUI

/// The words of Settings > About > Acknowledgements.
enum AcknowledgementsText {
    static let title = "Acknowledgements"
    static let help = "Crosstune uses these open source packages."
}

/// A package's license and notice, as text to read and copy.
private struct LicenseText: View {
    let package: Acknowledgement

    var body: some View {
        // One text per paragraph, since a single text taller than the largest layer draws nothing.
        VStack(alignment: .leading, spacing: 12) {
            ForEach(package.licenseParagraphs.enumerated(), id: \.offset) { _, paragraph in
                Text(paragraph)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.platform(.subheadline, mac: .body))
        .foregroundStyle(Palette.textPrimary)
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#if !os(macOS)
    /// The About page's Acknowledgements row opens the list of packages with this.
    struct AcknowledgementsRoute: Hashable {}

    /// The open source packages in the app, each opening its license on the stack the page is in.
    struct AcknowledgementsPage: View {
        var body: some View {
            GroupedForm {
                Section {
                    ForEach(Acknowledgement.all) { package in
                        NavigationLink(package.name, value: package)
                    }
                } header: {
                    SettingsHelp(AcknowledgementsText.help)
                }
            }
            .navigationTitle(AcknowledgementsText.title)
            .toolbarTitleDisplayMode(.inline)
            .navigationDestination(for: Acknowledgement.self) { package in
                LicensePage(package: package)
                    .clearsPadBottomBar()
            }
        }
    }

    private struct LicensePage: View {
        let package: Acknowledgement

        var body: some View {
            GroupedForm {
                Section {
                    LicenseText(package: package)
                        .padding(.vertical, 4)
                }
            }
            .navigationTitle(package.name)
            .toolbarTitleDisplayMode(.inline)
        }
    }
#else
    /// The open source packages in the app beside the chosen one's license, in a sheet over the
    /// Settings window.
    struct AcknowledgementsSheet: View {
        /// Holds the longest name on one line, also beside a scroll bar that always shows.
        private static let listWidth: CGFloat = 220

        @Environment(\.dismiss) private var dismiss
        @State private var selectedID = Acknowledgement.all.first?.id

        var body: some View {
            MacSheet(
                title: AcknowledgementsText.title, subtitle: AcknowledgementsText.help,
                size: .overSettings(width: MacSettingsTabs.size.width), cancel: nil,
                primary: .init(AccountView.done) { dismiss() }, escape: { dismiss() }
            ) {
                HStack(spacing: 0) {
                    packageList
                        .frame(width: Self.listWidth)
                    Rectangle()
                        .fill(Palette.border)
                        .frame(width: 1)
                    license
                }
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(Palette.border)
                        .frame(height: 1)
                }
            }
            .shellSheet()
        }

        private var packageList: some View {
            List(
                selection: Binding {
                    selectedID
                } set: {
                    // A click below the last row would leave no license to read.
                    if let id = $0 { selectedID = id }
                }
            ) {
                ForEach(Acknowledgement.all) { package in
                    Text(package.name)
                        .font(MacStyle.body)
                        .lineLimit(1)
                        .macRowSelected(package.id == selectedID)
                        .listRowSeparator(.hidden)
                        .tag(package.id)
                }
            }
            .environment(\.defaultMinListRowHeight, MacStyle.sidebarRowHeight)
            .scrollContentBackground(.hidden)
            .background(Palette.surface)
        }

        @ViewBuilder private var license: some View {
            if let package = Acknowledgement.all.first(where: { $0.id == selectedID }) {
                ScrollView {
                    LicenseText(package: package)
                        .padding(MacStyle.sheetMargin)
                }
                .scrollBounceBehavior(.basedOnSize)
                // Each license opens at its top.
                .id(package.id)
            }
        }
    }
#endif
