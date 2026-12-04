import CrosstuneAnalytics
import CrosstuneAuth
import CrosstuneDiagnostics
import CrosstuneStore
import CrosstuneVocabulary
import SwiftUI

/// The words of the ask before sign-out deletes recordings and scans the plan has no room for.
/// `device` is the device's own name, such as iPhone.
public enum PlanLeftoversText {
    public static let exportFirst = "Export first"
    public static let deleteAndSignOut = "Delete and sign out"
    public static let cancel = "Cancel"

    /// Names only the kinds present, singular for one: "Delete 3 recordings and 2 scans from this
    /// iPhone?"
    nonisolated public static func title(_ leftovers: PlanLeftovers, device: String) -> String {
        AddDeviceTunesText.deleteTitle(
            CatalogContentCounts(tunes: 0, recordings: leftovers.recordings, scans: leftovers.scans), device: device)
    }

    nonisolated public static func body(device: String) -> String {
        "Your plan has no room for them in your account, so they are only on this \(device). Export them first to keep a copy."
    }
}

/// Where the ask before deleting plan leftovers at sign-out stands: asking, exporting first, or
/// neither. After an export the ask shows again, since the leftovers are still on the device.
@MainActor
@Observable
final class PlanLeftoversAsk {
    /// What sign-out found, nil once the person answered.
    private(set) var leftovers: PlanLeftovers?
    /// The leftovers last asked about, kept after an answer so the closing dialog keeps its title.
    private(set) var askedLeftovers: PlanLeftovers?
    /// Whether the ask shows. Its dialog clears this when it closes.
    var isAsking = false
    /// Whether the export sheet shows.
    var isExporting = false

    /// Shows the ask when sign-out refused only for plan leftovers, and says whether it did, so
    /// the caller shows any other failure itself.
    func signOutRefused(_ error: any Error) -> Bool {
        guard case AccountSession.LeaveError.onlyPlanLeftovers(let found) = error else { return false }
        leftovers = found
        askedLeftovers = found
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
        if leftovers != nil { isAsking = true }
    }

    /// Call when the person chose Delete and sign out. Returns the leftovers they agreed to lose,
    /// for ``AccountSession/signOut(deleting:)``.
    func deleteAndSignOut() -> PlanLeftovers? {
        defer { cancel() }
        return leftovers
    }

    /// Call when the person chose Cancel.
    func cancel() {
        leftovers = nil
        isAsking = false
    }
}

/// The ask before sign-out deletes plan leftovers, and the export sheet that Export first opens.
struct PlanLeftoversDialog: ViewModifier {
    @Bindable var ask: PlanLeftoversAsk
    let session: AccountSession
    /// Signs out, deleting the leftovers the person agreed to lose.
    let signOut: (PlanLeftovers) -> Void

    @Environment(\.analytics) private var analytics
    @Environment(\.diagnostics) private var diagnostics

    private var deviceName: String { DeviceFamily.current.name }

    func body(content: Content) -> some View {
        content
            .coversShell(ask.isAsking)
            .confirmationDialog(
                ask.askedLeftovers.map { PlanLeftoversText.title($0, device: deviceName) } ?? "",
                isPresented: $ask.isAsking, titleVisibility: .visible
            ) {
                Button(PlanLeftoversText.exportFirst) { ask.exportFirst() }
                Button(PlanLeftoversText.deleteAndSignOut, role: .destructive) {
                    if let leftovers = ask.deleteAndSignOut() { signOut(leftovers) }
                }
                Button(PlanLeftoversText.cancel, role: .cancel) { ask.cancel() }
            } message: {
                Text(PlanLeftoversText.body(device: deviceName))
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
