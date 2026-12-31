import CrosstuneAnalytics
import CrosstuneAuth
import CrosstuneDiagnostics
import CrosstuneStore
import CrosstuneSync
import SwiftUI

/// A sheet that holds work of the person, so the shell presents it on iPhone and iPad.
///
/// It names the sheet only. What the person types stays in the sheet's own state.
enum ShellPresentedSheet: Hashable, Identifiable {
    case importTunes(ImportEntry)
    case exportData
    case exportRecordings(PresentedRecordingExport)
    case signIn(AuthMode)
    case deleteAccount

    var id: Self { self }
}

/// The export of some recordings, and what follows once the files are handed off. A turn can make the
/// view that asked again, so `onDelivered` must reach nothing that belongs to that view.
struct PresentedRecordingExport: Hashable {
    let request: RecordingExportRequest
    var onDelivered: @MainActor (_ leftOut: String?) -> Void = { _ in }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.request.id == rhs.request.id }

    func hash(into hasher: inout Hasher) { hasher.combine(request.id) }
}

/// Opens a ``ShellPresentedSheet`` over one window. Compared by the place's identity, so a body pass
/// that hands down the same place leaves every reader alone.
struct ShellSheetOpener: Equatable {
    private let place: ShellPlace

    @MainActor init(place: ShellPlace) {
        self.place = place
    }

    /// - Parameter onClosed: Runs once the sheet has closed, also when the view that opened it is gone.
    @MainActor func callAsFunction(_ sheet: ShellPresentedSheet, onClosed: @escaping () -> Void = {}) {
        place.openSheet(sheet, onClosed: onClosed)
    }

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.place === rhs.place
    }
}

extension EnvironmentValues {
    /// Opens a ``ShellPresentedSheet`` on iPhone and iPad. Supplied by the shell; nil outside it.
    @Entry var openShellSheet: ShellSheetOpener?
}

#if os(iOS)
    /// Presents the ``ShellPresentedSheet`` that `place` has open from `host`.
    ///
    /// Put it above the switch between the compact and regular shells, never on a row or a page: a
    /// turn or a resize can make those again, and what was typed in the sheet goes with them.
    struct ShellPresentedSheets: ViewModifier {
        let place: ShellPlace
        let host: ShellSheetHost

        @Environment(\.store) private var store
        @Environment(\.analytics) private var analytics
        @Environment(\.diagnostics) private var diagnostics
        @Environment(AccountSession.self) private var session: AccountSession?
        @Environment(SyncEngine.self) private var engine: SyncEngine?

        func body(content: Content) -> some View {
            content
                .sheet(item: place.presentedSheet(from: host), onDismiss: place.presentedSheetClosed) { sheet in
                    switch sheet {
                    case .importTunes(let entry):
                        ImportSheet(entry: entry)
                    case .exportData:
                        ExportDataSheet(
                            store: store, engine: session?.syncEngine,
                            isOffline: { [session] in session?.isOffline ?? true },
                            analytics: analytics, diagnostics: diagnostics)
                    case .exportRecordings(let export):
                        RecordingExportSheet(
                            request: export.request, engine: engine, analytics: analytics, diagnostics: diagnostics,
                            onDelivered: export.onDelivered)
                    case .signIn(let mode):
                        SignInSheet(mode: mode)
                    case .deleteAccount:
                        if let session { DeleteAccountSheet(session: session) }
                    }
                }
        }
    }
#endif
