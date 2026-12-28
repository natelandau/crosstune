import Foundation
import GRDB

extension StoreWriter {
    /// Stores the server's settings row, from a pull or from the result of a push. While a newer change of
    /// the row waits here, only the server's answers about AI are taken, and the rest stays as it is here.
    ///
    /// The time of a change decides for every other field, but not for these answers. A no stops AI on
    /// every device, so the server's no is never held back by another setting that waits here, and a no
    /// given here waits until the server has it. A yes counts on the server only from a device that
    /// has seen its latest answer, which the server reads from the row's `server_seq`. So the answers and the
    /// `server_seq` change together, and only here. Changed apart, the server refuses a real yes again
    /// and again, or takes one that was given before the person could know of a no.
    ///
    /// - Parameters:
    ///   - isWaitingChangeOlder: Whether the server's row replaces the change that waits here. True also
    ///     when none waits.
    ///   - result: The result of the push that the row comes with, or nil for a pull.
    /// - Returns: Whether the server's row settles the waiting change, which then leaves the outbox.
    func applySettings(
        _ wire: JSONObject, isWaitingChangeOlder: Bool, from result: PushResult? = nil
    ) throws -> Bool {
        let server = try UserSettings(wire: wire)
        let answers = UserSettings.aiAnswers.compactMap { field -> (field: UserSettings.CodingKeys, isYes: Bool)? in
            guard case .bool(let isYes) = wire[field.rawValue] else { return nil }
            return (field, isYes)
        }
        let waiting = try Outbox.entry(db, table: .userSettings, rowID: server.id)?.data ?? [:]
        let refused = answers.filter { $0.isYes && waiting[$0.field.rawValue] == .bool(false) }.map(\.field)
        let here = try UserSettings.fetchOne(db, key: server.id)
        if let here, server.serverSeq < here.serverSeq {
            // The row here came from the server later than this one, so nothing of this one is news. A change
            // that was not pushed stays queued.
            guard result != nil, isWaitingChangeOlder else { return false }
            if !refused.isEmpty { try queueNoAgain(refused, of: here) }
            return refused.isEmpty
        }
        let isSettled: Bool
        if isWaitingChangeOlder {
            try server.upsert(db)
            if !refused.isEmpty { try queueNoAgain(refused, of: server) }
            isSettled = refused.isEmpty
        } else {
            // The row that this device has already, such as its own push that a pull brings back.
            guard var stored = here, server.serverSeq > stored.serverSeq else { return false }
            var taken: [UserSettings.CodingKeys] = []
            var settled: Set<String> = []
            for answer in answers {
                let field = answer.field.rawValue
                if waiting[field] == .bool(false) { continue }
                if waiting[field] == .bool(true) {
                    // The person could know of this no, so the yes is an answer to it.
                    if !answer.isYes, result?.sawLatestRow == true { continue }
                    settled.insert(field)
                }
                taken.append(answer.field)
                stored.setAIAnswer(answer.field, to: answer.isYes)
            }
            stored.serverSeq = server.serverSeq
            // The clock of another device can be ahead. The next change here is stamped after this time, so
            // the server does not take it for one made before its row. The change that waits keeps its time.
            stored.updatedAt = max(stored.updatedAt, server.updatedAt)
            try stored.update(db, columns: taken + [.serverSeq, .updatedAt])
            try leaveOutOfPush(settled, of: UserSettings.self, id: server.id)
            isSettled = false
        }

        // The person allowed it on another device, unless a newer no from here is on its way there.
        let noWaits = answers.contains { waiting[$0.field.rawValue] == .bool(false) }
        if !noWaits || isWaitingChangeOlder && isSettled, answers.contains(where: \.isYes) {
            try setMeta(.aiReadingTurnedOff, to: false)
        }
        return isSettled
    }

    /// Queues each no again on top of `newest`, without the other answers that waited.
    private func queueNoAgain(_ fields: [UserSettings.CodingKeys], of newest: UserSettings) throws {
        try leaveOutOfPush(UserSettings.pushedOnlyWhenChanged, of: UserSettings.self, id: newest.id)
        var row = newest
        for field in fields { row.setAIAnswer(field, to: false) }
        try put(row, changed: Set(fields.map(\.rawValue)), at: newest.updatedAt)
    }
}

extension UserSettings {
    fileprivate mutating func setAIAnswer(_ field: CodingKeys, to isAllowed: Bool) {
        switch field {
        case .aiPhotosAllowed: aiPhotosAllowed = isAllowed
        case .aiTextAllowed: aiTextAllowed = isAllowed
        default: assertionFailure("expected an answer about AI, got \(field.rawValue)")
        }
    }
}
