import CrosstuneAnalytics
import CrosstuneAuth
import CrosstuneDesign
import CrosstuneDiagnostics
import CrosstuneStore
import CrosstuneVocabulary
import OSLog
import SwiftUI

/// The account in a sheet of its own, for screens that have no Settings form to hold
/// ``AccountSections``.
public struct AccountView: View {
    public static let done = "Done"

    let session: AccountSession

    @Environment(\.dismiss) private var dismiss

    public init(session: AccountSession) {
        self.session = session
    }

    public var body: some View {
        #if os(macOS)
            MacSheet(
                title: AccountSections.title, size: .fitted(.medium), cancel: nil,
                primary: .init(Self.done) { dismiss() }, escape: { dismiss() }
            ) {
                VStack(alignment: .leading, spacing: MacForm.sectionGap) {
                    AccountSections(session: session)
                }
            }
            .shellSheet()
        #else
            NavigationStack {
                GroupedForm {
                    AccountSections(session: session)
                }
                .navigationTitle(AccountSections.title)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        SheetCloseButton { dismiss() }
                    }
                }
            }
            .shellSheet()
        #endif
    }
}

/// The account's section of a form: who is signed in, sign-out, and account deletion, or with no
/// account, the ways to one.
///
/// Not Clerk's `UserProfileView`, which always offers its own sign-out and so would skip the
/// guard that keeps unsent changes from being deleted with the catalog.
public struct AccountSections: View {
    nonisolated public static let title = "Account"
    public static let signOut = "Sign out"
    public static let offlineFooter = "Signing out and deleting your account need a connection."
    public static let updateRequiredFooter =
        "Signing out and deleting your account need the latest version of Crosstune."
    public static let signedInOffline = "Signed in (offline)"
    /// Sign-out refused because the device's own tunes cannot be read.
    public static let deviceCatalogUnreadableTitle = "Can't sign out yet"

    /// Under ``deviceCatalogUnreadableTitle``. `device` is the device's own name, such as iPhone.
    nonisolated public static func deviceCatalogUnreadableBody(device: String) -> String {
        "Crosstune can't read the tunes on this \(device), so it can't tell whether they are all in your account. "
            + "Update Crosstune, then try again."
    }

    private static let logger = Logger(subsystem: "app.crosstune.Crosstune", category: "account")

    let session: AccountSession
    #if os(macOS)
        /// Cards shown between the account and the delete card, such as the catalog summary.
        private let extraCards: AnyView?
    #endif

    @State private var pending = false
    @State private var signOutFailure: String?
    @State private var countsState: DeleteAccountSheet.CountsState = .loading
    @State private var showsDeleteSheet = false
    @State private var unsendableFilesAsk = UnsendableFilesAsk()
    #if DEBUG
        /// The sample's store, which the counts read in place of a session's.
        @Environment(\.store) private var sampleStore
    #endif

    public init(session: AccountSession) {
        self.session = session
        #if os(macOS)
            extraCards = nil
        #endif
    }

    #if os(macOS)
        /// - Parameter extraCards: Cards shown after the account and before the delete card,
        ///   which always comes last.
        init(session: AccountSession, @ViewBuilder extraCards: () -> some View) {
            self.session = session
            self.extraCards = AnyView(extraCards())
        }

        /// The Mac's cards, in order.
        enum MacGroup: Hashable {
            /// Who is signed in, with Sign out.
            case identity
            /// The caller's cards.
            case extraCards
            /// Delete account, alone in its card and last, as a destructive action goes.
            case deleteAccount
        }

        nonisolated static let macGroups: [MacGroup] = [.identity, .extraCards, .deleteAccount]
        /// Signing out keeps everything on the server, so on the Mac it is an ordinary action.
        nonisolated static let macSignOutRole: MacButtonStyle.Role = .secondary
        nonisolated static let macDeleteRole: MacButtonStyle.Role = .destructive
        /// The delete row's button, beside the row that names the account.
        nonisolated static let deleteAccountMac = "Delete…"

        public var body: some View {
            ForEach(Self.macGroups, id: \.self) { group in
                switch group {
                // With no account there is nothing to sign out of or delete.
                case .identity: if session.isDevice { DeviceAccountSection() } else { macIdentity }
                case .extraCards: extraCards
                case .deleteAccount: if !session.isDevice { macDelete }
                }
            }
        }

        private var macIdentity: some View {
            let blocked = session.isOffline || session.updateRequired
            return MacFormSection(Self.title, failure: blocked ? nil : signOutFailure) {
                // Why Sign out is disabled reads under the account it would sign out.
                MacSettingsRow(
                    Self.identity(session),
                    help: Self.footer(
                        isOffline: session.isOffline, updateRequired: session.updateRequired, failure: nil)
                ) {
                    MacSettingsButton(Self.signOut, role: Self.macSignOutRole) { signOut() }
                        .disabled(pending || session.isOffline)
                        .modifier(
                            UnsendableFilesDialog(ask: unsendableFilesAsk, session: session) { signOut(deleting: $0) }
                        )
                        // The Settings window stays open from one user to the next.
                        .onChange(of: session.clerkUserID) { signOutFailure = nil }
                }
            }
        }

        private var macDelete: some View {
            MacFormSection {
                MacSettingsRow(DeleteAccountSheet.title, help: DeleteAccountSheet.cannotUndo) {
                    MacSettingsButton(Self.deleteAccountMac, role: Self.macDeleteRole) { openDeleteSheet() }
                        .disabled(pending || session.isOffline)
                        .sheet(isPresented: $showsDeleteSheet) {
                            DeleteAccountSheet(session: session, counts: countsState)
                        }
                        #if DEBUG
                            .opensForSample(.deleteAccount, when: sampleStore != nil) { openSampleDeleteSheet() }
                        #endif
                }
            }
        }
    #else
        public var body: some View {
            // With no account there is nothing to sign out of or delete.
            if session.isDevice {
                DeviceAccountSection()
            } else {
                accountSection
            }
        }

        private var accountSection: some View {
            Section {
                Text(Self.identity(session))
                Button(Self.signOut, role: .destructive) { signOut() }
                    .disabled(pending || session.isOffline)
                    .modifier(
                        UnsendableFilesDialog(ask: unsendableFilesAsk, session: session) { signOut(deleting: $0) }
                    )
                    .onChange(of: session.clerkUserID) { signOutFailure = nil }
                Button(DeleteAccountSheet.title, role: .destructive) { openDeleteSheet() }
                    .disabled(pending || session.isOffline)
                    .sheet(isPresented: $showsDeleteSheet) {
                        DeleteAccountSheet(session: session, counts: countsState)
                    }
                    #if DEBUG
                        .opensForSample(.deleteAccount, when: sampleStore != nil) { openSampleDeleteSheet() }
                    #endif
            } header: {
                Text(Self.title)
            } footer: {
                if let footer = Self.footer(
                    isOffline: session.isOffline, updateRequired: session.updateRequired, failure: signOutFailure)
                {
                    Text(footer)
                }
            }
        }
    #endif

    #if DEBUG
        private func openSampleDeleteSheet() {
            showsDeleteSheet = true
            Task {
                countsState = (try? await sampleStore?.accountCounts()).map { .available($0) } ?? .unavailable
            }
        }
    #endif

    /// Why sign-out and deletion are disabled, or the last sign-out failure while they are not.
    static func footer(isOffline: Bool, updateRequired: Bool, failure: String?) -> String? {
        if updateRequired { return updateRequiredFooter }
        return isOffline ? offlineFooter : failure
    }

    /// What the failure line says after a sign-out failed.
    static func signOutFailureMessage(_ error: any Error) -> String {
        guard case AccountSession.LeaveError.deviceCatalogUnreadable = error else { return failureMessage(error) }
        return deviceCatalogUnreadableTitle + "\n" + deviceCatalogUnreadableBody(device: DeviceFamily.current.name)
    }

    /// Clerk has no user until it loads, so offline the row says so instead of an email.
    static func identity(_ session: AccountSession) -> String {
        identity(email: session.email, phase: session.phase, hasNetwork: session.hasNetwork)
    }

    /// Reads the connection alone, not ``AccountSession/isOffline``, which an update required
    /// also sets while the connection is fine.
    static func identity(email: String?, phase: AccountSession.Phase, hasNetwork: Bool) -> String {
        if let email { return email }
        if hasNetwork, case .signedIn(let userID, confirmed: true) = phase { return userID }
        return signedInOffline
    }

    /// Opens at once and counts in the background: the delete itself runs on the server, so a
    /// missing store or a failed query never keeps the sheet from showing, only the count list.
    private func openDeleteSheet() {
        countsState = .loading
        showsDeleteSheet = true
        Task {
            guard let store = session.store else {
                Self.logger.error("No open store to count for the delete sheet")
                countsState = .unavailable
                return
            }
            do {
                countsState = .available(try await store.accountCounts())
            } catch {
                Self.logger.error("Could not count account data: \(error, privacy: .public)")
                countsState = .unavailable
            }
        }
    }

    /// Signs out, or asks first when the only unsent work is recordings and scans that cannot reach
    /// the account. `unsendableFiles` are those the person agreed to delete.
    private func signOut(deleting unsendableFiles: UnsendableFiles? = nil) {
        run(failure: $signOutFailure) { try await session.signOut(deleting: unsendableFiles) }
    }

    private func run(failure: Binding<String?>, _ action: @escaping @MainActor () async throws -> Void) {
        pending = true
        failure.wrappedValue = nil
        let userID = session.clerkUserID
        Task {
            defer { pending = false }
            do {
                try await action()
            } catch {
                // A sign-out can fail once the user is signed out, and the next one must not see it.
                guard session.clerkUserID == userID else {
                    Self.logger.error("Sign-out failed after the user changed: \(error, privacy: .private)")
                    return
                }
                if unsendableFilesAsk.signOutRefused(error) { return }
                failure.wrappedValue = Self.signOutFailureMessage(error)
            }
        }
    }
}

/// The Account group with no account: where the tunes are kept, and the two ways to an account.
struct DeviceAccountSection: View {
    nonisolated static let notSignedIn = "Not signed in"
    nonisolated static let createAccount = "Create a free account"
    nonisolated static let alreadyHaveAccount = SignInCopy.alreadyHaveAccount

    /// Under "Not signed in", naming `device`.
    nonisolated static func onlyOnThisDevice(_ device: DeviceFamily) -> String {
        "Your tunes are only on this \(device.name). A free account keeps them safe if you lose or replace it, "
            + "and opens them on your other devices and the web."
    }

    @Environment(\.analytics) private var analytics
    @Environment(\.store) private var store
    @Environment(\.diagnostics) private var diagnostics
    @State private var model: AccountOfferModel?
    @State private var authMode: AuthMode?

    var body: some View {
        content
    }

    /// Records the offer as shown once, however many views carry the task.
    private func showOffer() async {
        let made = AccountOfferModel(
            place: .settings, analytics: analytics, store: store, diagnostics: diagnostics)
        model = made
        await made.shown()
    }

    private func createAccount() {
        model?.answered(.create)
        authMode = .signUp
    }

    @ViewBuilder private var content: some View {
        #if os(macOS)
            MacFormSection(AccountSections.title) {
                // The text runs the card's width, with the ways to an account under it.
                VStack(alignment: .leading, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Self.notSignedIn)
                            .font(MacStyle.body)
                            .foregroundStyle(Palette.textPrimary)
                        Text(Self.onlyOnThisDevice(.current))
                            .font(MacStyle.secondary)
                            .foregroundStyle(Palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: 8) {
                        MacSettingsButton(Self.createAccount, role: .primary) { createAccount() }
                        MacSettingsButton(Self.alreadyHaveAccount) { authMode = .signIn }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
            }
            .task { await showOffer() }
            .sheet(item: $authMode) { SignInSheet(mode: $0) }
        #else
            Section {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.notSignedIn)
                    Text(Self.onlyOnThisDevice(.current))
                        .font(.footnote)
                        .foregroundStyle(.textSecondary)
                }
                .task { await showOffer() }
                Button(Self.createAccount) { createAccount() }
                    .sheet(item: $authMode) { SignInSheet(mode: $0) }
                Button(Self.alreadyHaveAccount) { authMode = .signIn }
            } header: {
                Text(AccountSections.title)
            }
        #endif
    }
}
