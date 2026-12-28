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
    ///   - push: The change that the row answers, when it comes with the result of a push.
    /// - Returns: Whether the server's row settles the waiting change, which then leaves the outbox.
    func applySettings(
        _ wire: JSONObject, isWaitingChangeOlder: Bool,
        answering push: (sent: OutboxEntry, status: PushResult.Status)? = nil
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
            guard push != nil, isWaitingChangeOlder else { return false }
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
                    if !answer.isYes, try isInformedYes(field, over: wire, stored: stored, answering: push) {
                        continue
                    }
                    settled.insert(field)
                }
                taken.append(answer.field)
                stored.setAIAnswer(answer.field, to: answer.isYes)
            }
            stored.serverSeq = server.serverSeq
            try stored.update(db, columns: taken + [.serverSeq])
            try leaveOutOfPush(settled, of: UserSettings.self, id: server.id)
            isSettled = false
        }

        // The person allowed it on another device, unless a newer no from here is on its way there.
        let noWaits = answers.contains { waiting[$0.field.rawValue] == .bool(false) }
        if !noWaits || isWaitingChangeOlder && isSettled, answers.contains(where: \.isYes) {
            try setMeta(.aiReadingTurnedOff, to: false)
        }
        try setMeta(
            .serverAIAnswers, to: Dictionary(uniqueKeysWithValues: answers.map { ($0.field.rawValue, $0.isYes) }))
        return isSettled
    }

    /// Queues each no again on top of `newest`, without the other answers that waited.
    private func queueNoAgain(_ fields: [UserSettings.CodingKeys], of newest: UserSettings) throws {
        try leaveOutOfPush(UserSettings.pushedOnlyWhenChanged, of: UserSettings.self, id: newest.id)
        var row = newest
        for field in fields { row.setAIAnswer(field, to: false) }
        try put(row, changed: Set(fields.map(\.rawValue)), at: newest.updatedAt)
    }

    /// Whether the person gave the yes that waits here with the no of the server's row in view, or for a
    /// question that the account had no answer to. Only the result of a push can bring a no of that kind:
    /// one that this push made, or that was known before it.
    private func isInformedYes(
        _ field: String, over wire: JSONObject, stored: UserSettings,
        answering push: (sent: OutboxEntry, status: PushResult.Status)?
    ) throws -> Bool {
        guard let push, push.status == .applied, let sent = push.sent.data else { return false }
        // The server refuses a yes only when it holds an answer that this device has not seen.
        let isUpToDate = UserSettings.aiAnswers.allSatisfy { answer in
            !(sent[answer.rawValue] == .bool(true) && wire[answer.rawValue] == .bool(false))
        }
        guard isUpToDate else { return false }
        if sent[field] == .bool(false) { return true }
        if let known = try meta(.serverAIAnswers, as: [String: Bool].self) { return known[field] == false }
        // The first row of the account, made by this push: its no is only the server's default.
        let created = UserSettings.CodingKeys.createdAt.rawValue
        guard stored.serverSeq == 0, let sentTime = sent[created], let storedTime = wire[created] else { return false }
        return Self.sameStoredValue(sentTime, storedTime)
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
