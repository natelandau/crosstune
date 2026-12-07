import CrosstuneAPI
import CrosstuneAnalytics
import CrosstuneTestSupport
import Foundation
import HTTPTypes
import OpenAPIRuntime
import Synchronization
import Testing

@testable import CrosstuneAuth

/// Hands out token 1 of ``fakeUserID``, and token 2 when asked for a fresh one.
private struct RefreshingTokens: TokenProvider {
    func token(refresh: Bool) async throws -> String? { sessionToken(fakeUserID, id: refresh ? 2 : 1) }
}

/// Answers with the given statuses in order.
private final class ScriptedTransport: ClientTransport {
    private let statuses: Mutex<[HTTPResponse.Status]>

    init(_ statuses: [HTTPResponse.Status]) {
        self.statuses = Mutex(statuses)
    }

    func send(
        _ request: HTTPRequest, body: HTTPBody?, baseURL: URL, operationID: String
    ) async throws -> (HTTPResponse, HTTPBody?) {
        (HTTPResponse(status: statuses.withLock { $0.removeFirst() }), nil)
    }
}

/// The Keychain the tests can reach: the data protection keychain needs entitlements the test host
/// does not have.
private func testKeychain() -> KeychainSessionTokens { KeychainSessionTokens(usesDataProtectionKeychain: false) }

/// Hands out the token of `userID` on every call.
private struct TokensOf: TokenProvider {
    let userID: String
    func token(refresh: Bool) async throws -> String? { sessionToken(userID) }
}

/// Answers every request with an empty 204.
private struct NoContentTransport: ClientTransport {
    func send(
        _ request: HTTPRequest, body: HTTPBody?, baseURL: URL, operationID: String
    ) async throws -> (HTTPResponse, HTTPBody?) {
        (HTTPResponse(status: .noContent), nil)
    }
}

/// Keeps tokens in memory, counts every save it is asked for, and fails the first `failing` saves.
private final class CountingTokenStore: SessionTokenStore {
    private let state: Mutex<(saves: Int, failing: Int)>
    private let saved = InMemorySessionTokens()

    init(failing: Int = 0) {
        state = Mutex((0, failing))
    }

    var saves: Int { state.withLock { $0.saves } }

    func save(_ token: String, for userID: String) throws {
        let fails = state.withLock {
            $0.saves += 1
            guard $0.failing > 0 else { return false }
            $0.failing -= 1
            return true
        }
        if fails { throw RequestFailed() }
        try saved.save(token, for: userID)
    }

    func token(for userID: String) throws -> String? { try saved.token(for: userID) }
    func remove(for userID: String) throws { try saved.remove(for: userID) }
    func savedUserIDs() throws -> Set<String> { try saved.savedUserIDs() }
}

/// The API client the session makes for ``fakeUserID``, saving tokens to `savedTokens`.
@MainActor
private func client(
    tokens: any TokenProvider, savedTokens: any SessionTokenStore, transport: any ClientTransport = NoContentTransport()
) -> CrosstuneAPI.Client {
    AccountSession.makeClient(
        origin: URL(string: "https://api.example.com")!, userID: fakeUserID, tokens: tokens,
        savedTokens: savedTokens, clientVersion: "0.7.0", analytics: .noop, transport: transport,
        onUnauthorized: {}, onAccountDeleted: {}, onUpdateRequired: {})
}

/// A user ID no other test or earlier run uses, so the shared Keychain holds nothing for it.
private func unusedUserID() -> String { "user_test_\(UUID().uuidString)" }

@MainActor
@Suite(.timeLimit(.minutes(1))) struct SavedSessionTokensTests {
    @Test(
        arguments: [
            ([HTTPResponse.Status.noContent], 1),
            ([.unauthorized, .noContent], 2),
        ])
    func savesTheLatestTokenTheClientSendsForItsUser(statuses: [HTTPResponse.Status], sentTokenID: Int) async throws {
        let saved = InMemorySessionTokens()

        _ = try await client(tokens: RefreshingTokens(), savedTokens: saved, transport: ScriptedTransport(statuses))
            .deleteMeV1MeDelete()

        #expect(try saved.token(for: fakeUserID) == sessionToken(fakeUserID, id: sentTokenID))
    }

    @Test func neverSavesAnotherUsersToken() async throws {
        let saved = InMemorySessionTokens()

        let refused = await #expect(throws: ClientError.self) {
            _ = try await client(tokens: TokensOf(userID: "user_b"), savedTokens: saved).deleteMeV1MeDelete()
        }

        #expect(refused?.underlyingError is NotSignedIn)

        #expect(try saved.token(for: fakeUserID) == nil)
        #expect(try saved.token(for: "user_b") == nil)
    }

    @Test func writesAnUnchangedTokenOnce() async throws {
        let saved = CountingTokenStore()
        let api = client(tokens: TokensOf(userID: fakeUserID), savedTokens: saved)

        for _ in 0..<3 { _ = try await api.deleteMeV1MeDelete() }

        #expect(saved.saves == 1)
    }

    @Test func retriesAFailedSaveOnTheNextRequest() async throws {
        let saved = CountingTokenStore(failing: 1)
        let api = client(tokens: TokensOf(userID: fakeUserID), savedTokens: saved)

        _ = try await api.deleteMeV1MeDelete()
        _ = try await api.deleteMeV1MeDelete()

        #expect(try saved.token(for: fakeUserID) == sessionToken(fakeUserID))
    }

    @Test func theKeychainKeepsEachUsersLatestToken() throws {
        let tokens = testKeychain()
        let first = unusedUserID()
        let second = unusedUserID()
        defer {
            try? tokens.remove(for: first)
            try? tokens.remove(for: second)
        }

        try tokens.save(sessionToken(first, id: 1), for: first)
        try tokens.save(sessionToken(first, id: 2), for: first)
        try tokens.save(sessionToken(second, id: 1), for: second)

        #expect(try tokens.token(for: first) == sessionToken(first, id: 2))
        #expect(try tokens.token(for: second) == sessionToken(second, id: 1))
    }

    @Test func removingATokenFromTheKeychainKeepsOtherUsersTokens() throws {
        let tokens = testKeychain()
        let removed = unusedUserID()
        let kept = unusedUserID()
        defer {
            try? tokens.remove(for: removed)
            try? tokens.remove(for: kept)
        }

        try tokens.save(sessionToken(removed), for: removed)
        try tokens.save(sessionToken(kept), for: kept)
        try tokens.remove(for: removed)

        #expect(try tokens.token(for: removed) == nil)
        #expect(try tokens.token(for: kept) == sessionToken(kept))
    }

    @Test func theKeychainListsEachUserWithASavedToken() throws {
        let tokens = testKeychain()
        let saved = unusedUserID()
        let removed = unusedUserID()
        defer {
            try? tokens.remove(for: saved)
            try? tokens.remove(for: removed)
        }

        try tokens.save(sessionToken(saved), for: saved)
        try tokens.save(sessionToken(removed), for: removed)
        try tokens.remove(for: removed)

        let listed = try tokens.savedUserIDs()
        #expect(listed.contains(saved))
        #expect(!listed.contains(removed))
    }

    /// iOS keeps Keychain items when the app is deleted, so a reinstall finds tokens whose
    /// folders went with the app.
    @Test func launchRemovesEachSavedTokenWhoseUserHasNoFolder() async throws {
        let root = TemporaryRoot()
        let suite = TemporaryDefaults("saved-tokens-launch")
        let saved = InMemorySessionTokens()
        try root.open("user_c").close()
        try saved.save("token-c", for: "user_c")
        try saved.save("token-d", for: "user_d")

        let session = AccountSession.forTesting(
            services: SessionServices(
                account: SettableClerk(), tokens: FixedToken(), savedTokens: saved,
                ownerCheck: FixedDeviceOwnerCheck(answer: true), transport: UnavailableTransport(),
                watchesNetwork: false, removeExports: {}),
            remembered: RememberedUser(defaults: suite.defaults), root: root.url, uploads: HookedUploads())
        await session.savedTokenCleanup?.value

        #expect(try saved.token(for: "user_c") == "token-c")
        #expect(try saved.token(for: "user_d") == nil)
    }

    /// A root that cannot be listed says nothing about which folders exist, so every token stays.
    @Test func aRootThatCannotBeListedKeepsEverySavedToken() throws {
        let root = TemporaryRoot()
        let file = root.url.appending(path: "not-a-folder")
        try FileManager.default.createDirectory(at: root.url, withIntermediateDirectories: true)
        try Data().write(to: file)
        let saved = InMemorySessionTokens()
        try saved.save("token-c", for: "user_c")

        AccountSession.removeSavedTokensWithoutFolders(root: file, savedTokens: saved)

        #expect(try saved.token(for: "user_c") == "token-c")
    }
}
