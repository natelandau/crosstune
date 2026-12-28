import CrosstuneAPI
import CrosstuneCommands
import Foundation
import os

private let logger = Logger(subsystem: "app.crosstune.Crosstune", category: "import")

/// Reads the sources of an import for an account, whose reads the API counts.
public actor AccountImportAPI: ImportService {
    private let client: Client
    private let readClient: Client
    private let userID: String
    private let deviceReads: DeviceReadCount
    private let requests: ImportRequests
    /// The device's count on its way to the account, which every later request waits for.
    private var sending: Task<Void, any Error>?
    /// The reads of this account that have no answer yet.
    private var runningReads = 0

    /// - Parameters:
    ///   - client: Sends a request with a body only once, as `readClient` does, unless it is a PUT.
    ///   - readClient: Waits long enough for an AI read, over `URLSessionTransport.crosstuneAIRead`.
    ///   - userID: The account that both clients sign requests for.
    ///   - deviceReads: The reads made on this device without an account.
    public init(
        client: Client, readClient: Client, userID: String, deviceReads: DeviceReadCount,
        isOffline: @escaping @Sendable @MainActor () -> Bool,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.client = client
        self.readClient = readClient
        self.userID = userID
        self.deviceReads = deviceReads
        requests = ImportRequests(isOffline: isOffline, sleep: sleep)
    }

    public func allowance() async throws -> ReadAllowance {
        try await sendDeviceReads()
        return try await loadAllowance()
    }

    public func readPhoto(
        _ jpeg: Data, page: Int, isAllowed: @escaping SendCheck.Question
    ) async throws -> ReadResult {
        try await read(.init(imageBase64: jpeg.base64EncodedString()), page: page, isAllowed: isAllowed)
    }

    public func readText(_ text: String, isAllowed: @escaping SendCheck.Question) async throws -> ReadResult {
        try await read(.init(text: text), isAllowed: isAllowed)
    }

    public func playlist(_ link: String, position: String?) async throws -> PlaylistPart {
        PlaylistPart(
            try await requests.result(.playlist) { [client] in
                try await client.importPlaylist(.init(position: position, url: link))
            })
    }

    /// Adds the free reads used without an account to the account. Call it after sign-in. It sends
    /// nothing when the account already has them, so call it again after a failure. A read and
    /// ``allowance()`` call it first, so the account never seems to have more free reads than it has.
    public func sendDeviceReads() async throws {
        if let sending { return try await Self.wait(for: sending) }
        guard let used = deviceReads.unsentReads(for: userID) else { return }
        let task = Task {
            defer { sending = nil }
            let runningBefore = runningReads
            let allowance = try await requests.result(.allowance) { [client] in
                try await client.raiseImportAllowance(used: used)
            }
            let running = max(runningBefore, runningReads)
            deviceReads.accountHas(max(used, allowance.used - running), userID: userID)
        }
        sending = task
        try await Self.wait(for: task)
    }

    /// Waits for a task that others can also wait for. Stops waiting when the caller is cancelled,
    /// and leaves the task to finish.
    private static func wait(for task: Task<Void, any Error>) async throws {
        let (end, continuation) = AsyncThrowingStream<Void, any Error>.makeStream()
        Task {
            do {
                try await task.value
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        do {
            for try await _ in end {}
        } catch {
            try Task.checkCancellation()
            throw error
        }
        try Task.checkCancellation()
    }

    private func loadAllowance() async throws -> ReadAllowance {
        let runningBefore = runningReads
        let allowance = ReadAllowance(
            try await requests.result(.allowance) { [client] in try await client.importAllowance() })
        recordUsed(allowance.used, running: max(runningBefore, runningReads))
        return allowance
    }

    /// Records the account's count on the device. The API counts a read as it starts, and takes it
    /// back when the AI gives no answer. So the `running` reads may not count in the end, and each
    /// one that does is recorded when it ends.
    private func recordUsed(_ used: Int, running: Int) {
        deviceReads.accountHas(max(0, used - running), userID: userID)
    }

    /// Records the count after a read that the account counts but whose answer does not give it.
    /// The read has its own failure to show, so a failed load only leaves the count to the next
    /// allowance or read.
    private func recordUsedAfterFailure() async throws {
        try await Self.wait(
            for: Task {
                do {
                    _ = try await loadAllowance()
                } catch {
                    logger.error(
                        "The AI reads of the account were not loaded: \(String(describing: error), privacy: .public)")
                }
            })
    }

    private func read(
        _ body: Components.Schemas.ReadRequest, page: Int? = nil, isAllowed: @escaping SendCheck.Question
    ) async throws -> ReadResult {
        try await sendDeviceReads()
        let response: Components.Schemas.ReadResponse
        runningReads += 1
        do {
            response = try await requests.send(.read, isAllowed: isAllowed) { [readClient] in
                try await readClient.importRead(body)
            }
            runningReads -= 1
        } catch {
            runningReads -= 1
            if error.wasAnswered || error.error as? ImportFailure == .freeLimit { try await recordUsedAfterFailure() }
            throw error.error
        }
        recordUsed(response.allowance.used, running: runningReads)
        return ReadResult(
            tunes: response.tunes.map { FoundTune($0, page: page) }, allowance: ReadAllowance(response.allowance))
    }
}

/// Reads the sources of an import for a person with no account. The API takes no token here and
/// cannot count for the person, so the device counts, with the limits that the API gives.
public actor PublicImportAPI: ImportService {
    private let client: Client
    private let readClient: Client
    private let installID: @Sendable () -> String
    private let deviceReads: DeviceReadCount
    private let isPremium: @Sendable () async -> Bool
    private let requests: ImportRequests
    /// The limits of both plans, from the last answer. A read asks for them when there are none.
    private var limits: ReadAllowance?

    /// - Parameters:
    ///   - client: Has no session token, and sends a request with a body only once, as `readClient` does.
    ///   - readClient: Waits long enough for an AI read, over `URLSessionTransport.crosstuneAIRead`.
    ///   - installID: Reads the install's random ID, from ``PublicSearch/installID(in:)``.
    ///   - deviceReads: The reads made on this device, which decide whether a read is sent.
    ///   - isPremium: Whether the device has Premium without an account, asked at each read.
    public init(
        client: Client, readClient: Client, installID: @escaping @Sendable () -> String, deviceReads: DeviceReadCount,
        isPremium: @escaping @Sendable () async -> Bool, isOffline: @escaping @Sendable @MainActor () -> Bool,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.client = client
        self.readClient = readClient
        self.installID = installID
        self.deviceReads = deviceReads
        self.isPremium = isPremium
        requests = ImportRequests(isOffline: isOffline, sleep: sleep)
    }

    public func allowance() async throws -> ReadAllowance {
        deviceReads.allowance(limits: try await loadLimits(), isPremium: await isPremium())
    }

    public func readPhoto(
        _ jpeg: Data, page: Int, isAllowed: @escaping SendCheck.Question
    ) async throws -> ReadResult {
        try await read(.photo, .init(imageBase64: jpeg.base64EncodedString()), page: page, isAllowed: isAllowed)
    }

    public func readText(_ text: String, isAllowed: @escaping SendCheck.Question) async throws -> ReadResult {
        try await read(.text, .init(text: text), isAllowed: isAllowed)
    }

    public func playlist(_ link: String, position: String?) async throws -> PlaylistPart {
        PlaylistPart(
            try await requests.result(.playlist) { [client, installID] in
                try await client.publicImportPlaylist(.init(position: position, url: link), installID: installID())
            })
    }

    private func read(
        _ kind: DeviceReadCount.Kind, _ body: Components.Schemas.ReadRequest, page: Int? = nil,
        isAllowed: @escaping SendCheck.Question
    ) async throws -> ReadResult {
        // With no limits to check, nothing is sent: the read could be past the free ones
        let known = if let limits { limits } else { try await loadLimits() }
        let isPremium = await isPremium()
        let running = try deviceReads.start(kind, limits: known, isPremium: isPremium)
        do {
            let response = try await requests.send(.read, isAllowed: isAllowed) { [readClient, installID] in
                try await readClient.publicImportRead(body, installID: installID())
            }
            deviceReads.finish(running, wasAnswered: true)
            let answered = ReadAllowance(response.allowance)
            limits = answered
            return ReadResult(
                tunes: response.tunes.map { FoundTune($0, page: page) },
                allowance: deviceReads.allowance(limits: answered, isPremium: isPremium))
        } catch {
            deviceReads.finish(running, wasAnswered: error.wasAnswered)
            throw error.error
        }
    }

    private func loadLimits() async throws -> ReadAllowance {
        let loaded = ReadAllowance(
            try await requests.result(.allowance) { [client, installID] in
                try await client.publicImportAllowance(installID: installID())
            })
        limits = loaded
        return loaded
    }
}
