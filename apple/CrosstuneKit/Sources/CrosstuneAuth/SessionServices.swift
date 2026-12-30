import ClerkKit
import CrosstuneAPI
import CrosstuneExport
import CrosstuneSync
import Foundation
import OpenAPIRuntime
import OpenAPIURLSession

/// The person Clerk holds a session for.
struct ClerkAccountUser: Equatable {
    let id: String
    let createdAt: Date
    /// Whether the primary email is a Clerk test address. Nil when Clerk has no email. The email
    /// itself stays inside the Clerk adapter.
    var isTestAccount: Bool? = nil
}

/// Who Clerk has signed in, so a test can sign people in and out without Clerk.
@MainActor
protocol ClerkAccount: AnyObject {
    var isLoaded: Bool { get }
    var user: ClerkAccountUser? { get }
    func signOut() async throws
}

/// Reads the shared Clerk instance, so views that read a session's phase follow its changes.
@MainActor
final class SharedClerkAccount: ClerkAccount {
    var isLoaded: Bool { Clerk.shared.isLoaded }
    var user: ClerkAccountUser? {
        Clerk.shared.user.map {
            ClerkAccountUser(
                id: $0.id, createdAt: $0.createdAt,
                isTestAccount: $0.primaryEmailAddress.map { isTestAccountEmail($0.emailAddress) })
        }
    }

    func signOut() async throws {
        try await Clerk.shared.auth.signOut()
    }
}

/// What a session uses that belongs to the whole process or device, so a test can replace it.
@MainActor
struct SessionServices {
    let account: any ClerkAccount
    let tokens: any TokenProvider
    /// Keeps each account's latest session token after it signs out.
    let savedTokens: any SessionTokenStore
    /// Confirms the device owner before data from an account that is signed out is shown.
    let ownerCheck: any DeviceOwnerCheck
    /// Sends every API request.
    let transport: any ClientTransport
    /// Sends an AI read of an import, which takes longer than other requests. Nil uses `transport`.
    var readTransport: (any ClientTransport)?
    /// Whether the session follows the device's network path. Without it the session counts as
    /// having a network.
    let watchesNetwork: Bool
    let removeExports: () -> Void
    /// Replaces the API that each account's sync engine talks to. Nil uses the live API.
    var syncAPI: ((_ userID: String) -> any SyncAPI)?
    /// The AI reads made on this device without an account.
    var deviceReads = DeviceReadCount(defaults: .standard)

    static var live: SessionServices {
        SessionServices(
            account: SharedClerkAccount(), tokens: ClerkTokens(), savedTokens: KeychainSessionTokens(),
            ownerCheck: LocalAuthenticationCheck(), transport: URLSessionTransport.crosstune,
            readTransport: URLSessionTransport.crosstuneAIRead, watchesNetwork: true,
            removeExports: ExportWorkFolder.removeLeftovers)
    }
}
