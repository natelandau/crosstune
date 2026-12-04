import CrosstuneAuth
import CrosstuneDesign
import CrosstuneStore
import CrosstuneVocabulary
import SwiftUI

/// The words of the choice a person makes on signing in when this device and the account both
/// hold tunes, recordings, or scans. `device` is the device's own name, such as iPhone.
public enum AddDeviceTunesText {
    public static let note = "A tune that is in both shows twice."
    public static let addThem = "Add them"
    public static let cancelSignIn = "Cancel sign-in"
    public static let deleteBody = "They are not in your account and cannot be brought back."
    public static let delete = "Delete"

    nonisolated public static func title(device: String) -> String {
        "Add this \(device)'s tunes to your account?"
    }

    nonisolated public static func deviceCounts(_ counts: CatalogContentCounts, device: String) -> String {
        "This \(device): \(countList(counts))"
    }

    nonisolated public static func accountCounts(_ counts: CatalogContentCounts) -> String {
        "Your account: \(countList(counts))"
    }

    nonisolated public static func deleteFromDevice(device: String) -> String {
        "Delete from this \(device)"
    }

    /// The second ask's title, naming only the kinds the device holds.
    nonisolated public static func deleteTitle(_ counts: CatalogContentCounts, device: String) -> String {
        let kinds = countParts(counts).filter { !$0.hasPrefix("0 ") }
        let listed = kinds.formatted(.list(type: .and).locale(Locale(identifier: "en")))
        return "Delete \(listed) from this \(device)?"
    }

    nonisolated private static func countList(_ counts: CatalogContentCounts) -> String {
        countParts(counts).joined(separator: ", ")
    }

    nonisolated private static func countParts(_ counts: CatalogContentCounts) -> [String] {
        [
            StatsCopy.count(counts.tunes, "tune", "tunes"),
            StatsCopy.count(counts.recordings, "recording", "recordings"),
            StatsCopy.count(counts.scans, "scan", "scans"),
        ]
    }
}

/// What shows in place of the account's catalog while a sign-in from the device catalog waits for
/// the account's first pull and then for the person's choice. Cancel sign-in stays reachable the
/// whole time, so a pull that cannot land never leaves the person stuck.
public struct DeviceSignInView: View {
    let session: AccountSession

    @State private var failure: String?
    @State private var isCancelling = false
    /// The last choice shown, kept while the sheet closes so its counts do not blank.
    @State private var choice: Choice?

    private struct Choice: Identifiable {
        let device: CatalogContentCounts
        let account: CatalogContentCounts
        var id: String { "choice" }
    }

    public init(session: AccountSession) {
        self.session = session
    }

    public var body: some View {
        // Blank while the binding is read, so a copy that continues without asking shows no wait.
        if session.deviceSignIn == .opening {
            Color.clear
        } else {
            waiting
        }
    }

    private var waiting: some View {
        VStack(spacing: 16) {
            ProgressView()
            Button(AddDeviceTunesText.cancelSignIn) { cancel() }
                .buttonStyle(.tinted)
                .disabled(isCancelling)
            if let failure, !isChoosing {
                Text(failure)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Palette.textSecondary)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Only a choice closes the sheet, and the choice changes the step.
        .sheet(item: $choice) { choice in
            AddDeviceTunesSheet(
                session: session, device: choice.device, account: choice.account, failure: failure,
                isCancelling: isCancelling, cancel: cancel)
        }
        .onChange(of: session.deviceSignIn, initial: true) { _, step in
            if case .choosing(let device, let account) = step {
                choice = Choice(device: device, account: account)
            } else {
                choice = nil
            }
        }
    }

    private var isChoosing: Bool { choice != nil }

    private func cancel() {
        isCancelling = true
        failure = nil
        Task {
            do {
                try await session.cancelSignIn()
            } catch {
                failure = error.localizedDescription
            }
            isCancelling = false
        }
    }
}

/// The second ask before the device's tunes are deleted, since they exist nowhere else.
@MainActor
@Observable
final class DeleteDeviceTunesAsk {
    /// Whether the second ask shows. Its dialog clears this when it closes, as Cancel does.
    var isShown = false
    private let delete: @MainActor () async -> Void

    init(delete: @escaping @MainActor () async -> Void) {
        self.delete = delete
    }

    /// Call when the person chose Delete from this device.
    func show() {
        isShown = true
    }

    /// Call when the person confirmed with Delete.
    func confirm() async {
        isShown = false
        await delete()
    }
}

/// The choice on signing in: add the device's tunes to the account, delete them from the device after a
/// second ask, or cancel the sign-in. Nothing closes it but a choice.
struct AddDeviceTunesSheet: View {
    let session: AccountSession
    let device: CatalogContentCounts
    let account: CatalogContentCounts
    let failure: String?
    let isCancelling: Bool
    let cancel: () -> Void

    @State private var deleteAsk: DeleteDeviceTunesAsk

    init(
        session: AccountSession, device: CatalogContentCounts, account: CatalogContentCounts, failure: String?,
        isCancelling: Bool, cancel: @escaping () -> Void
    ) {
        self.session = session
        self.device = device
        self.account = account
        self.failure = failure
        self.isCancelling = isCancelling
        self.cancel = cancel
        _deleteAsk = State(initialValue: DeleteDeviceTunesAsk { await session.deleteDeviceTunes() })
    }

    private var deviceName: String { DeviceFamily.current.name }

    var body: some View {
        content
            .interactiveDismissDisabled()
            .coversShell(deleteAsk.isShown)
    }

    private func deleteDialog<Anchor: View>(_ anchor: Anchor) -> some View {
        anchor.confirmationDialog(
            AddDeviceTunesText.deleteTitle(device, device: deviceName), isPresented: $deleteAsk.isShown,
            titleVisibility: .visible
        ) {
            Button(AddDeviceTunesText.delete, role: .destructive) {
                Task { await deleteAsk.confirm() }
            }
        } message: {
            Text(AddDeviceTunesText.deleteBody)
        }
    }

    private var lines: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(AddDeviceTunesText.deviceCounts(device, device: deviceName))
            Text(AddDeviceTunesText.accountCounts(account))
            Text(AddDeviceTunesText.note)
                .foregroundStyle(Palette.textSecondary)
            if let failure {
                Text(failure)
                    .foregroundStyle(Palette.textSecondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var content: some View {
        #if os(macOS)
            MacSheet(
                title: AddDeviceTunesText.title(device: deviceName), size: .fitted(.standard),
                cancel: .cancel(AddDeviceTunesText.cancelSignIn, isEnabled: !isCancelling) { cancel() },
                primary: MacSheetAction(AddDeviceTunesText.addThem, isEnabled: !isCancelling) {
                    session.addDeviceTunes()
                },
                // Escape answers nothing: every way out of this sheet is a choice about the person's tunes.
                escape: {}
            ) {
                deleteDialog(
                    Button(AddDeviceTunesText.deleteFromDevice(device: deviceName)) { deleteAsk.show() }
                        .buttonStyle(.mac(.destructive))
                        .disabled(isCancelling))
            } content: {
                lines
                    .font(MacStyle.body)
                    .foregroundStyle(Palette.textPrimary)
            }
            .shellSheet()
        #else
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(AddDeviceTunesText.title(device: deviceName))
                        .font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                        .fixedSize(horizontal: false, vertical: true)
                    lines
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
            .sheetActions {
                Button(AddDeviceTunesText.addThem) { session.addDeviceTunes() }
                    .disabled(isCancelling)
            } secondary: {
                deleteDialog(
                    Button(AddDeviceTunesText.deleteFromDevice(device: deviceName), role: .destructive) {
                        deleteAsk.show()
                    }
                    .disabled(isCancelling))
                Button(AddDeviceTunesText.cancelSignIn) { cancel() }
                    .disabled(isCancelling)
            }
            .presentationDetents([.medium, .large])
            .shellSheet()
        #endif
    }
}
