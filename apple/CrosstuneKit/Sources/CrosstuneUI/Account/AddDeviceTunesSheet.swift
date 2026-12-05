import CrosstuneAuth
import CrosstuneDesign
import CrosstuneStore
import CrosstuneVocabulary
import SwiftUI

/// The words of the choice a person makes on signing in when this device and the account both
/// hold tunes, recordings, or scans. `device` is the device's own name, such as iPhone.
public enum AddDeviceTunesText {
    public static let addThem = "Add them to my account"
    public static let cancelSignIn = "Cancel sign-in"
    public static let deleteBody = "They are not in your account and cannot be brought back."
    public static let delete = "Delete"

    nonisolated public static func title(device: String) -> String {
        "What should happen to this \(device)'s tunes?"
    }

    /// Under the title: everything the account holds, every kind named.
    nonisolated public static func accountLine(_ counts: CatalogContentCounts) -> String {
        "Your account already has \(listed(countParts(counts))). They stay either way."
    }

    /// What Add does, naming only the kinds the device holds, and the tunes the account then holds.
    nonisolated public static func addBody(
        device counts: CatalogContentCounts, account: CatalogContentCounts, device: String
    ) -> String {
        let total = StatsCopy.count(account.tunes + counts.tunes, "tune", "tunes")
        return "Your account gets this \(device)'s \(heldKinds(counts)), for \(total) in all. "
            + "A tune that is in both shows twice."
    }

    nonisolated public static func deleteFromDevice(device: String) -> String {
        "Delete them from this \(device)"
    }

    /// What Delete does, naming only the kinds the device holds.
    nonisolated public static func deleteChoiceBody(_ counts: CatalogContentCounts, device: String) -> String {
        let verb = isOne(counts) ? "is" : "are"
        return "The \(heldKinds(counts)) on this \(device) \(verb) deleted. Your account stays as it is."
    }

    /// Under Cancel sign-in.
    nonisolated public static func cancelCaption(device: String) -> String {
        "Keeps this \(device)'s tunes and signs out again."
    }

    /// The second ask's title, naming only the kinds the device holds.
    nonisolated public static func deleteTitle(_ counts: CatalogContentCounts, device: String) -> String {
        "Delete \(heldKinds(counts)) from this \(device)?"
    }

    /// The kinds `counts` holds, zeros left out, as a list.
    nonisolated private static func heldKinds(_ counts: CatalogContentCounts) -> String {
        listed(countParts(counts).filter { !$0.hasPrefix("0 ") })
    }

    /// Whether `counts` holds exactly one thing, which takes a singular verb.
    nonisolated private static func isOne(_ counts: CatalogContentCounts) -> Bool {
        counts.tunes + counts.recordings + counts.scans == 1
    }

    nonisolated private static func listed(_ parts: [String]) -> String {
        parts.formatted(.list(type: .and).locale(Locale(identifier: "en")))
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

    private var accountLine: some View {
        Text(AddDeviceTunesText.accountLine(account))
            .foregroundStyle(.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var choices: some View {
        ActionCard(prominent: true, action: { session.addDeviceTunes() }) {
            choiceWords(
                AddDeviceTunesText.addThem,
                AddDeviceTunesText.addBody(device: device, account: account, device: deviceName))
        }
        .disabled(isCancelling)
        deleteDialog(
            ActionCard(action: { deleteAsk.show() }) {
                choiceWords(
                    AddDeviceTunesText.deleteFromDevice(device: deviceName),
                    AddDeviceTunesText.deleteChoiceBody(device, device: deviceName), destructive: true)
            }
            .disabled(isCancelling))
        if let failure {
            Text(failure)
                .foregroundStyle(.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func choiceWords(_ title: String, _ body: String, destructive: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .bold()
                .foregroundStyle(destructive ? AnyShapeStyle(Palette.danger) : AnyShapeStyle(.textPrimary))
            Text(body)
                .font(.platform(.subheadline, mac: .body))
                .foregroundStyle(.textSecondary)
        }
    }

    private var cancelCaption: some View {
        Text(AddDeviceTunesText.cancelCaption(device: deviceName))
            .font(.platform(.footnote, mac: .secondary))
            .foregroundStyle(.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var content: some View {
        #if os(macOS)
            MacSheet(
                title: AddDeviceTunesText.title(device: deviceName), size: .fitted(.standard),
                cancel: .cancel(AddDeviceTunesText.cancelSignIn, isEnabled: !isCancelling) { cancel() },
                primary: nil,
                // Escape answers nothing: every way out of this sheet is a choice about the person's tunes.
                escape: {}
            ) {
                cancelCaption
            } content: {
                VStack(alignment: .leading, spacing: 12) {
                    accountLine
                    choices
                }
                .font(MacStyle.body)
            }
            .shellSheet()
        #else
            SheetPage(title: AddDeviceTunesText.title(device: deviceName)) {
                accountLine
                VStack(spacing: 12) { choices }
            }
            .sheetActions {
            } secondary: {
                Button(AddDeviceTunesText.cancelSignIn) { cancel() }
                    .disabled(isCancelling)
                cancelCaption
                    .multilineTextAlignment(.center)
            }
            .presentationDetents([.large])
            .shellSheet()
        #endif
    }
}
