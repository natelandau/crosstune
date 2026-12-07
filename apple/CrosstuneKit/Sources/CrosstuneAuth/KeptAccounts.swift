import CrosstuneAPI
import CrosstuneExport
import CrosstuneStore
import CrosstuneSync
import Foundation
import OpenAPIRuntime
import OpenAPIURLSession
import os

private let logger = Logger(subsystem: "app.crosstune.Crosstune", category: "account")

/// Asks the API whether an account was deleted, with a session token saved for it.
public protocol AccountStatusAPI: Sendable {
    /// - Throws: ``APIStatusError`` for any answer but a readable 200, and the transport's error
    ///   when the request never got one.
    func isDeleted(token: String) async throws -> Bool
}

/// The deleted check over the API: one request per question, never retried with another token.
public struct LiveAccountStatus: AccountStatusAPI {
    let origin: URL
    let clientVersion: String
    let transport: any ClientTransport
    let onUpdateRequired: @Sendable () async -> Void

    /// - Parameters:
    ///   - onUpdateRequired: Runs when the API refuses this build as too old.
    ///   - transport: Replaces URLSession in tests.
    public init(
        origin: URL, clientVersion: String, transport: any ClientTransport = URLSessionTransport.crosstune,
        onUpdateRequired: @escaping @Sendable () async -> Void = {}
    ) {
        self.origin = origin
        self.clientVersion = clientVersion
        self.transport = transport
        self.onUpdateRequired = onUpdateRequired
    }

    public func isDeleted(token: String) async throws -> Bool {
        let client = Client.savedToken(
            origin: origin, token: token, clientVersion: clientVersion, onUpdateRequired: onUpdateRequired,
            transport: transport)
        switch try await client.accountStatusV1AccountStatusPost() {
        case .ok(let answer): return try answer.body.json.deleted
        case .unauthorized: throw APIStatusError(status: 401)
        case .unprocessableContent: throw APIStatusError(status: 422)
        case .tooManyRequests(let busy):
            throw APIStatusError(status: 429, retryAfterSeconds: LiveSyncAPI.seconds(busy.headers.retryAfter))
        case .undocumented(let status, _): throw APIStatusError(status: status)
        }
    }
}

/// What was shared into the app for one user and not yet added: as a screen lists it, and as an
/// export writes it.
public struct SharedItems: Sendable, Equatable {
    /// Oldest first.
    public let listed: [LocalOnlyItem]
    public let exported: [SharedExportItem]

    public init(listed: [LocalOnlyItem], exported: [SharedExportItem]) {
        self.listed = listed
        self.exported = exported
    }

    public static let empty = SharedItems(listed: [], exported: [])
}

/// Reads what was shared into the app for each user and not yet added, which exists nowhere else
/// and goes with that user's kept data. The app sets it from the share extension's folder.
public struct SharedItemsNotYetAdded: Sendable {
    /// The users with at least one item waiting.
    public let users: @Sendable () -> Set<String>
    /// The items waiting for a user.
    public let items: @Sendable (_ userID: String) -> SharedItems

    public init(
        users: @escaping @Sendable () -> Set<String>, items: @escaping @Sendable (_ userID: String) -> SharedItems
    ) {
        self.users = users
        self.items = items
    }

    /// For a build that shares nothing.
    public static let none = SharedItemsNotYetAdded(users: { [] }, items: { _ in .empty })
}

/// The folders this device kept for accounts no one is signed in to, and the check that finds
/// which of those accounts the server deleted.
public enum KeptAccounts {
    /// A kept folder, and whether the server said its account was deleted.
    public struct Account: Equatable, Sendable, Identifiable {
        public let userID: String
        /// True once the server said the account was deleted, so its folder waits on the
        /// account-deleted screen.
        public let isDeleted: Bool

        public var id: String { userID }

        public init(userID: String, isDeleted: Bool) {
            self.userID = userID
            self.isDeleted = isDeleted
        }
    }

    /// Every kept folder under `root` but those of `except`, such as the signed-in user's, and every
    /// user in `withSharedItems`, whose items shared into the app wait with or without a folder.
    /// Call it to say on the signed-out screens what this device still holds. A folder whose mark
    /// cannot be read counts as not deleted, and the failure is logged.
    public static func list(
        root: URL = CrosstuneStore.defaultRoot, except: Set<String> = [], withSharedItems: Set<String> = []
    ) -> [Account] {
        listedUserIDs(root: root, except: except, withSharedItems: withSharedItems)
            .map { userID in Account(userID: userID, isDeleted: deletedMark(of: userID, root: root) ?? false) }
    }

    /// The kept folders ``list(root:except:withSharedItems:)`` lists that hold something the person
    /// can review: a deleted account's data, items shared into the app not yet added, or a file the
    /// server lacks. Reads each folder's mark and files through one connection.
    static func listHoldingFilesServerLacks(
        root: URL, except: Set<String>, withSharedItems: Set<String>
    ) -> [Account] {
        listedUserIDs(root: root, except: except, withSharedItems: withSharedItems).compactMap { userID in
            let read = CrosstuneStore.filesServerLacksAndDeletedMark(userID: userID, root: root)
            let isDeleted = deletedMark(from: read.deletedAt) ?? false
            guard isDeleted || withSharedItems.contains(userID) || read.holdsFiles else { return nil }
            return Account(userID: userID, isDeleted: isDeleted)
        }
    }

    private static func listedUserIDs(root: URL, except: Set<String>, withSharedItems: Set<String>) -> [String] {
        let sharedFor = withSharedItems.subtracting([CrosstuneStore.deviceStoreID])
        return Set(accountUserIDs(root: root) ?? []).union(sharedFor).subtracting(except).sorted()
    }

    /// Asks the API, once each, whether the account of each kept folder with a saved session token
    /// was deleted, and marks the folders of those it deleted for the account-deleted screen. Any
    /// other answer, no answer, or a token the API cannot verify changes nothing: data is never
    /// removed on a guess. A folder already marked, or one in `except`, is not asked about. Each
    /// failure is logged. Call it only while online.
    ///
    /// - Returns: The users whose folders this check marked.
    @concurrent
    @discardableResult
    public static func check(
        api: any AccountStatusAPI, tokens: any SessionTokenStore, root: URL = CrosstuneStore.defaultRoot,
        except: Set<String> = []
    ) async -> [String] {
        let unmarked = (accountUserIDs(root: root) ?? []).filter {
            !except.contains($0) && deletedMark(of: $0, root: root) == false
        }
        return await withTaskGroup(of: String?.self) { group in
            for userID in unmarked {
                group.addTask { await markIfDeleted(userID, api: api, tokens: tokens, root: root) }
            }
            var marked: [String] = []
            for await userID in group {
                if let userID { marked.append(userID) }
            }
            return marked.sorted()
        }
    }

    /// Asks the API whether `userID`'s account was deleted and marks their folder when it was.
    ///
    /// - Returns: `userID` when this call marked the folder, nil otherwise.
    private static func markIfDeleted(
        _ userID: String, api: any AccountStatusAPI, tokens: any SessionTokenStore, root: URL
    ) async -> String? {
        let token: String
        do {
            guard let saved = try tokens.token(for: userID) else { return nil }
            token = saved
        } catch {
            logger.error("A saved session token could not be read: \(error, privacy: .private)")
            return nil
        }
        do {
            guard try await api.isDeleted(token: token) else { return nil }
            return try CrosstuneStore.markAccountDeleted(userID: userID, root: root) == .written ? userID : nil
        } catch let refused as APIStatusError where refused.status == 401 || refused.status == 429 {
            logger.notice("The deleted check got no answer: status \(refused.status, privacy: .public)")
        } catch let failure as ClientError where failure.underlyingError is URLError {
            logger.notice("The deleted check could not reach the API: \(failure.underlyingError, privacy: .public)")
        } catch {
            logger.error("The deleted check failed: \(error, privacy: .private)")
        }
        return nil
    }

    /// The users with a folder under `root`, nil when it cannot be listed, which is logged.
    static func accountUserIDs(root: URL) -> [String]? {
        do {
            return try CrosstuneStore.accountUserIDs(root: root)
        } catch {
            logger.error(
                "Account folders under \(root.path(percentEncoded: false), privacy: .private) were not listed: \(error, privacy: .private)"
            )
            return nil
        }
    }

    /// Whether `userID`'s folder is marked deleted, nil when the mark cannot be read.
    private static func deletedMark(of userID: String, root: URL) -> Bool? {
        deletedMark(from: Result { try CrosstuneStore.accountDeletedAt(userID: userID, root: root) })
    }

    private static func deletedMark(from read: Result<Timestamp?, any Error>) -> Bool? {
        do {
            return try read.get() != nil
        } catch {
            logger.error("A kept folder's deleted mark could not be read: \(error, privacy: .private)")
            return nil
        }
    }
}
