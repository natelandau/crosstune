import CrosstuneAnalytics
import CrosstuneAuth
import CrosstuneDiagnostics
import CrosstuneStore
import SwiftUI

/// The sheet that brings tunes in, or the one that takes everything out.
enum ImportExportSheet: Hashable, Identifiable {
    case importTunes(ImportEntry)
    case exportData

    var id: Self { self }
}

/// Opens an import or export sheet over one window. Compared by the place's identity, so a body pass
/// that hands down the same place leaves every reader alone.
struct ImportExportOpener: Equatable {
    private let place: ShellPlace

    @MainActor init(place: ShellPlace) {
        self.place = place
    }

    @MainActor func callAsFunction(_ sheet: ImportExportSheet) {
        place.openImportExport(sheet)
    }

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.place === rhs.place
    }
}

extension EnvironmentValues {
    /// Opens the import and export sheets on iPhone and iPad. Supplied by the shell; nil outside it.
    @Entry var openImportExport: ImportExportOpener?
}

#if os(iOS)
    /// Presents the import or export sheet that `place` has open from `host`.
    ///
    /// Put it above the switch between the compact and regular shells, never on a row or a page: a
    /// turn or a resize can make those again, and what was typed in the sheet goes with them.
    struct ImportExportSheets: ViewModifier {
        let place: ShellPlace
        let host: ShellSheetHost

        @Environment(\.store) private var store
        @Environment(\.analytics) private var analytics
        @Environment(\.diagnostics) private var diagnostics
        @Environment(AccountSession.self) private var session: AccountSession?

        func body(content: Content) -> some View {
            content
                .sheet(item: place.importExportSheet(from: host), onDismiss: place.importExportClosed) { sheet in
                    switch sheet {
                    case .importTunes(let entry):
                        ImportSheet(entry: entry)
                    case .exportData:
                        ExportDataSheet(
                            store: store, engine: session?.syncEngine,
                            isOffline: { [session] in session?.isOffline ?? true },
                            analytics: analytics, diagnostics: diagnostics)
                    }
                }
        }
    }

    /// Presents Settings over a compact window. It stays above the switch between the shells, so an
    /// import open over Settings lives on while the window widens.
    struct SettingsSheetPresentation: ViewModifier {
        let place: ShellPlace

        func body(content: Content) -> some View {
            content
                .sheet(isPresented: isShown) {
                    SettingsSheet(place: place)
                }
        }

        private var isShown: Binding<Bool> {
            Binding {
                place.settingsSheetShown
            } set: {
                place.settingsSheetChanged(shown: $0)
            }
        }
    }
#endif
