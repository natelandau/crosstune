import CrosstuneAPI
import CrosstuneCommands
import Foundation

/// Reads the sources of an import for an account, whose reads the API counts.
public actor AccountImportAPI: ImportService {
    private let client: Client
    private let readClient: Client
    private let userID: String
    private let deviceReads: DeviceReadCount
    private let requests: ImportRequests
    /// The device's count on its way to the account, which every later request waits for.
    private var sending: Task<Void, any Error>?

    /// - Parameters:
    ///   - client: Sends a request with a body only once, as `readClient` does.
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
        let allowance = ReadAllowance(
            try await requests.result(.allowance) { [client] in try await client.importAllowance() })
        deviceReads.accountHas(allowance.used, userID: userID)
        return allowance
    }

    public func readPhoto(_ jpeg: Data, page: Int) async throws -> ReadResult {
        try await read(.init(imageBase64: jpeg.base64EncodedString()), page: page)
    }

    public func readText(_ text: String) async throws -> ReadResult {
        try await read(.init(text: text))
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
        if let sending { return try await sending.value }
        guard let used = deviceReads.unsentReads(for: userID) else { return }
        let task = Task {
            let allowance = try await requests.result(.allowance) { [client] in
                try await client.raiseImportAllowance(used: used)
            }
            deviceReads.accountHas(allowance.used, userID: userID)
        }
        sending = task
        defer { sending = nil }
        try await task.value
    }

    private func read(_ body: Components.Schemas.ReadRequest, page: Int? = nil) async throws -> ReadResult {
        try await sendDeviceReads()
        let response = try await requests.result(.read) { [readClient] in try await readClient.importRead(body) }
        deviceReads.accountHas(response.allowance.used, userID: userID)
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

    public func readPhoto(_ jpeg: Data, page: Int) async throws -> ReadResult {
        try await read(.photo, .init(imageBase64: jpeg.base64EncodedString()), page: page)
    }

    public func readText(_ text: String) async throws -> ReadResult {
        try await read(.text, .init(text: text))
    }

    public func playlist(_ link: String, position: String?) async throws -> PlaylistPart {
        PlaylistPart(
            try await requests.result(.playlist) { [client, installID] in
                try await client.publicImportPlaylist(.init(position: position, url: link), installID: installID())
            })
    }

    private func read(
        _ kind: DeviceReadCount.Kind, _ body: Components.Schemas.ReadRequest, page: Int? = nil
    ) async throws -> ReadResult {
        // With no limits to check, nothing is sent: the read could be past the free ones
        let known = if let limits { limits } else { try await loadLimits() }
        let isPremium = await isPremium()
        let running = try deviceReads.start(kind, limits: known, isPremium: isPremium)
        do {
            let response = try await requests.send(.read) { [readClient, installID] in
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
