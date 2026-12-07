import CrosstuneAnalytics
import CrosstuneAuth
import CrosstuneDiagnostics
import CrosstuneStore
import CrosstuneVocabulary
import SwiftUI

/// The words of the ask before sign-out deletes recordings and scans that cannot reach the
/// account. `device` is the device's own name, such as iPhone.
public enum UnsendableFilesText {
    public static let exportFirst = "Export first"
    public static let deleteAndSignOut = "Delete and sign out"
    public static let cancel = "Cancel"

    /// Names only the kinds present, singular for one: "Delete 3 recordings and 2 scans from this
    /// iPhone?"
    nonisolated public static func title(_ unsendableFiles: UnsendableFiles, device: String) -> String {
        AddDeviceTunesText.deleteTitle(
            CatalogContentCounts(tunes: 0, recordings: unsendableFiles.recordings, scans: unsendableFiles.scans),
            device: device)
    }

    /// Says why the files cannot reach the account: the plan has no room, the server refused them,
    /// or some of each.
    nonisolated public static func body(_ unsendableFiles: UnsendableFiles, device: String) -> String {
        let reason =
            switch unsendableFiles.reason {
            case .noRoomInPlan: "Your plan has no room for them in your account"
            case .refused: "They could not be saved to your account"
            case .someOfEach: "Some do not fit your plan and some could not be saved to your account"
            }
        return "\(reason), so they are only on this \(device). Export them first to keep a copy."
    }
}

/// Where the ask before deleting unsendable files at sign-out stands: asking, exporting first, or
/// neither. After an export the ask shows again, since the files are still on the device.
@MainActor
@Observable
final class UnsendableFilesAsk {
    /// What sign-out found, nil once the person answered.
    private(set) var unsendableFiles: UnsendableFiles?
    /// The files last asked about, kept after an answer so the closing dialog keeps its title.
    private(set) var askedFiles: UnsendableFiles?
    /// Whether the ask shows. Its dialog clears this when it closes.
    var isAsking = false
    /// Whether the export sheet shows.
    var isExporting = false

    /// Shows the ask when sign-out refused only for unsendable files, and says whether it did, so
    /// the caller shows any other failure itself.
    func signOutRefused(_ error: any Error) -> Bool {
        guard case AccountSession.LeaveError.onlyUnsendableFiles(let found) = error else { return false }
        unsendableFiles = found
        askedFiles = found
        isAsking = true
        return true
    }

    /// Call when the person chose Export first.
    func exportFirst() {
        isAsking = false
        isExporting = true
    }

    /// Call when the export sheet closed, exported or not.
    func exportClosed() {
        isExporting = false
        if unsendableFiles != nil { isAsking = true }
    }

    /// Call when the person chose Delete and sign out. Returns the files they agreed to lose,
    /// for ``AccountSession/signOut(deleting:)``.
    func deleteAndSignOut() -> UnsendableFiles? {
        defer { cancel() }
        return unsendableFiles
    }

    /// Call when the person chose Cancel.
    func cancel() {
        unsendableFiles = nil
        isAsking = false
    }
}

/// The ask before sign-out deletes unsendable files, and the export sheet that Export first opens.
struct UnsendableFilesDialog: ViewModifier {
    @Bindable var ask: UnsendableFilesAsk
    let session: AccountSession
    /// Signs out, deleting the files the person agreed to lose.
    let signOut: (UnsendableFiles) -> Void

    @Environment(\.analytics) private var analytics
    @Environment(\.diagnostics) private var diagnostics

    private var deviceName: String { DeviceFamily.current.name }

    func body(content: Content) -> some View {
        content
            .coversShell(ask.isAsking)
            .confirmationDialog(
                ask.askedFiles.map { UnsendableFilesText.title($0, device: deviceName) } ?? "",
                isPresented: $ask.isAsking, titleVisibility: .visible
            ) {
                Button(UnsendableFilesText.exportFirst) { ask.exportFirst() }
                Button(UnsendableFilesText.deleteAndSignOut, role: .destructive) {
                    if let unsendableFiles = ask.deleteAndSignOut() { signOut(unsendableFiles) }
                }
                Button(UnsendableFilesText.cancel, role: .cancel) { ask.cancel() }
            } message: {
                Text(ask.askedFiles.map { UnsendableFilesText.body($0, device: deviceName) } ?? "")
            }
            .sheet(
                isPresented: $ask.isExporting, onDismiss: { ask.exportClosed() },
                content: {
                    ExportDataSheet(
                        store: session.store, engine: session.syncEngine,
                        isOffline: { [session] in session.isOffline },
                        analytics: analytics, diagnostics: diagnostics)
                })
    }
}
