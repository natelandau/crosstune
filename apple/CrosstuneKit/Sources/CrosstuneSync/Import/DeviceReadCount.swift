import Foundation
import Synchronization

/// Counts the AI reads made on this device without an account, because the API counts only for
/// accounts. It follows the API's rule: a read counts when the AI answered.
///
/// The count of free reads never goes down, and it also takes over the count of each account that
/// signs in here. Signing out and in then never gives new free reads.
public final class DeviceReadCount: Sendable {
    enum Kind: Sendable { case photo, text }

    /// A read that is under way. End it with ``finish(_:wasAnswered:)``.
    struct RunningRead: Sendable {
        fileprivate let kind: Kind
        fileprivate let isFree: Bool
        fileprivate let month: String
    }

    private enum Key {
        static let used = "importReadsUsed"
        static let photoPages = "importPhotoPages"
        /// The UTC month that `photoPages` is for, such as `2026-12`.
        static let photoPagesMonth = "importPhotoPagesMonth"
        static let sentUsed = "importReadsSent"
        static let sentUserID = "importReadsSentUserID"
    }

    /// The reads under way. They hold their place in the limits, so two reads at once never pass one.
    private struct Running {
        var freeReads = 0
        var photoPages = 0
    }

    private nonisolated(unsafe) let defaults: UserDefaults
    private let now: @Sendable () -> Date
    /// Also makes each change of the stored counts one step.
    private let running = Mutex(Running())

    public init(defaults: UserDefaults, now: @escaping @Sendable () -> Date = { Date() }) {
        self.defaults = defaults
        self.now = now
    }

    /// The free reads used on this device, without the ones under way.
    public var used: Int { defaults.integer(forKey: Key.used) }

    /// `limits` with this device's own counts, and only the limits of the person's plan. The reads
    /// under way are in the counts, as they are in the ones of an account.
    func allowance(limits: ReadAllowance, isPremium: Bool) -> ReadAllowance {
        running.withLock { running in
            ReadAllowance(
                used: used + running.freeReads, limit: isPremium ? nil : limits.limit,
                photoPagesThisMonth: photoPages(in: currentMonth) + running.photoPages,
                photoPagesPerMonth: isPremium ? limits.photoPagesPerMonth : nil,
                monthResetsOn: isPremium ? limits.monthResetsOn : nil)
        }
    }

    /// Takes a place for one read in `limits`, which hold the limits of both plans.
    ///
    /// - Throws: The limit that leaves no place. The read must not be sent then.
    func start(_ kind: Kind, limits: ReadAllowance, isPremium: Bool) throws(ImportFailure) -> RunningRead {
        let read = RunningRead(kind: kind, isFree: !isPremium, month: currentMonth)
        try running.withLock { running throws(ImportFailure) in
            if read.isFree {
                if let limit = limits.limit, used + running.freeReads >= limit { throw .freeLimit }
                running.freeReads += 1
            } else if kind == .photo, let limit = limits.photoPagesPerMonth,
                photoPages(in: read.month) + running.photoPages >= limit
            {
                throw .monthlyLimit
            }
            if kind == .photo { running.photoPages += 1 }
        }
        return read
    }

    /// Ends a read, and counts it when the AI answered.
    func finish(_ read: RunningRead, wasAnswered: Bool) {
        running.withLock { running in
            if read.isFree { running.freeReads -= 1 }
            if read.kind == .photo { running.photoPages -= 1 }
            guard wasAnswered else { return }
            if read.isFree { defaults.set(used + 1, forKey: Key.used) }
            // A page can end after one of the next month, whose count must stay
            if read.kind == .photo, read.month >= defaults.string(forKey: Key.photoPagesMonth) ?? "" {
                defaults.set(photoPages(in: read.month) + 1, forKey: Key.photoPages)
                defaults.set(read.month, forKey: Key.photoPagesMonth)
            }
        }
    }

    /// The count to send to an account, or nil when the account already has it.
    func unsentReads(for userID: String) -> Int? {
        running.withLock { _ in
            let sent = sentReads(to: userID)
            return used > sent ? used : nil
        }
    }

    /// Records that the API counts at least `used` free reads for an account, which this device then
    /// has used too. The API can take back a read that got no answer, so pass only reads that count for
    /// good. A lower count is then an old answer.
    func accountHas(_ used: Int, userID: String) {
        running.withLock { _ in
            defaults.set(max(self.used, used), forKey: Key.used)
            defaults.set(max(sentReads(to: userID), used), forKey: Key.sentUsed)
            defaults.set(userID, forKey: Key.sentUserID)
        }
    }

    private func sentReads(to userID: String) -> Int {
        defaults.string(forKey: Key.sentUserID) == userID ? defaults.integer(forKey: Key.sentUsed) : 0
    }

    private var currentMonth: String {
        now().formatted(Date.ISO8601FormatStyle(timeZone: .gmt).year().month())
    }

    private func photoPages(in month: String) -> Int {
        defaults.string(forKey: Key.photoPagesMonth) == month ? defaults.integer(forKey: Key.photoPages) : 0
    }
}
