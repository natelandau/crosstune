import CrosstuneAnalytics
import CrosstuneAuth
import CrosstuneDesign
import CrosstuneDiagnostics
import CrosstuneStore
import SwiftUI

/// Bringing tunes in and taking them out, each group with its help above its row. Import reads
/// only the local store; export needs a connection only for files this device does not hold.
struct ImportExportSections: View {
    nonisolated static let title = "Import and Export"
    nonisolated static let importHeader = "Import"
    nonisolated static let importHelp =
        "Add many tunes at once. You will get a chance to review before Crosstune adds them."
    nonisolated static let moreInfo = "More Info"
    nonisolated static let exportHeader = "Export"
    nonisolated static let exportHelp =
        "Save your tunes, recordings, and scans to your device in a single zip file."
    /// The Mac's row buttons, which open a sheet and so end in an ellipsis.
    nonisolated static let importMac = "\(importHeader)…"
    nonisolated static let exportMac = "\(exportHeader)…"

    /// The import help with "More Info" linking to the public help page, as one run of text so
    /// the link follows the sentence.
    nonisolated static var importHelpText: AttributedString {
        var link = AttributedString(moreInfo)
        link.link = ImportCopy.helpURL
        return AttributedString("\(importHelp) ") + link
    }

    nonisolated static let readListsWithAI = "Read Lists with AI"
    nonisolated static let readListsWithAIHelp =
        "Crosstune sends photos and lists it can't read on this device to Anthropic, an AI company. If you are under 18, ask a parent or guardian first."

    /// Nil until the settings are read, which leaves out the switch.
    let model: SettingsModel?

    @Environment(\.store) private var store
    #if os(macOS)
        // The Settings window has no layout that changes, so this view presents its own sheets.
        @Environment(\.analytics) private var analytics
        @Environment(\.diagnostics) private var diagnostics
        @Environment(AccountSession.self) private var session: AccountSession?
        @State private var showsImport = false
        @State private var showsExport = false
    #else
        @Environment(\.openImportExport) private var openImportExport
    #endif

    var body: some View {
        #if os(macOS)
            // One card: each row says what it does, and its button opens the sheet.
            MacFormSection(failure: model?.readListsWithAIFailure) {
                MacSettingsRow(ImportCopy.title, attributedHelp: Self.importHelpText) {
                    importButton(MacSettingsButton(Self.importMac, action: showImport))
                }
                .tint(Palette.accent)
                if let model {
                    MacSettingsRow(Self.readListsWithAI, help: Self.readListsWithAIHelp) {
                        MacSettingsSwitch(Self.readListsWithAI, isOn: readsListsWithAI(model))
                    }
                }
                MacSettingsRow(ExportDataSheet.title, help: Self.exportHelp) {
                    exportButton(MacSettingsButton(Self.exportMac, action: showExport))
                }
            }
            // On the card and never on a row. Allowing AI in the import changes the card's rows, and
            // the sheet of a row that is made again loses the import.
            .sheet(isPresented: $showsImport) {
                ImportSheet(entry: .settings)
            }
            .sheet(isPresented: $showsExport) {
                ExportDataSheet(
                    store: store, engine: session?.syncEngine,
                    isOffline: { [session] in session?.isOffline ?? true },
                    analytics: analytics, diagnostics: diagnostics)
            }
        #else
            Section {
                importButton(Button(ImportCopy.title, action: showImport))
            } header: {
                SettingsHelp(attributed: Self.importHelpText, title: Self.importHeader)
                    .tint(Palette.accent)
            }
            if let model {
                Section {
                    Toggle(Self.readListsWithAI, isOn: readsListsWithAI(model))
                } header: {
                    SettingsHelp(Self.readListsWithAIHelp)
                } footer: {
                    SettingsFailure(model.readListsWithAIFailure)
                }
            }
            Section {
                exportButton(Button(ExportDataSheet.title, action: showExport))
            } header: {
                SettingsHelp(Self.exportHelp, title: Self.exportHeader)
            }
        #endif
    }

    private func readsListsWithAI(_ model: SettingsModel) -> Binding<Bool> {
        Binding(get: { model.readsListsWithAI }, set: { model.setReadsListsWithAI($0) })
    }

    private func importButton(_ button: some View) -> some View {
        button
            .disabled(store == nil)
            #if DEBUG
                .opensForSample(.importTunes, when: store != nil, showImport)
            #endif
    }

    private func exportButton(_ button: some View) -> some View {
        button
            .disabled(store == nil)
            #if DEBUG
                .opensForSample(.export, when: store != nil, showExport)
            #endif
    }

    private func showImport() {
        #if os(macOS)
            showsImport = true
        #else
            openImportExport?(.importTunes(.settings))
        #endif
    }

    private func showExport() {
        #if os(macOS)
            showsExport = true
        #else
            openImportExport?(.exportData)
        #endif
    }
}
