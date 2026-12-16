import CrosstuneStore
import CrosstuneVocabulary
import Foundation

/// One person's name as the library holds it: its most common spelling, how many recordings and
/// tunes carry it, and when a row holding it last changed.
public struct NameUse: Sendable, Hashable {
    public var name: String
    public var recordings: Int
    public var tunes: Int
    public var lastUsedAt: Date
}

/// The shared list of names behind the name editor's suggestions and the rename command.
public enum NameIndex {
    /// Every name on a live recording, tune composer, or learned-from, grouped by fold. A tune
    /// counts once for a name, whether it is the composer or learned from. `lastUsedAt` is the
    /// newest `updatedAt` of a row holding the name.
    ///
    /// Names come from splitting the text fields, since the rows hold no lists yet.
    public static func build(recordings: [Recording], tunes: [Tune], userTunes: [UserTune]) -> [NameUse] {
        struct Mention {
            var name: String
            var recordingID: String?
            var tuneID: String?
            var usedAt: Timestamp
        }
        var mentions: [Mention] = []
        for recording in recordings where recording.deletedAt == nil {
            for name in Names.split(recording.players) {
                mentions.append(Mention(name: name, recordingID: recording.id, usedAt: recording.updatedAt))
            }
        }
        for tune in tunes where tune.deletedAt == nil {
            for name in Names.split(tune.composer) {
                mentions.append(Mention(name: name, tuneID: tune.id, usedAt: tune.updatedAt))
            }
        }
        for userTune in userTunes where userTune.deletedAt == nil {
            for name in Names.split(userTune.learnedFrom) {
                mentions.append(Mention(name: name, tuneID: userTune.tuneID, usedAt: userTune.updatedAt))
            }
        }
        return groupByFold(mentions, spelling: \.name).map { group in
            NameUse(
                name: group.shown,
                recordings: Set(group.members.compactMap(\.recordingID)).count,
                tunes: Set(group.members.compactMap(\.tuneID)).count,
                lastUsedAt: group.members.map(\.usedAt).max()!.date)
        }
    }

    /// The names used most recently, newest first, ties A to Z, without the excluded names. Call it
    /// for the suggestions shown before a person types.
    public static func recent(_ index: [NameUse], excluding excluded: [String], limit: Int = 5) -> [NameUse] {
        let sorted = available(index, excluding: excluded).sorted { a, b in
            a.lastUsedAt != b.lastUsedAt ? a.lastUsedAt > b.lastUsedAt : alphabetical(a, b)
        }
        return Array(sorted.prefix(limit))
    }

    /// The names with a word that starts with the query, those whose own start matches first, then
    /// A to Z, without the excluded names.
    public static func matches(_ index: [NameUse], query: String, excluding excluded: [String]) -> [NameUse] {
        let key = foldText(query)
        guard !key.isEmpty else { return [] }
        var starting: [NameUse] = []
        var inside: [NameUse] = []
        for use in available(index, excluding: excluded) {
            let folded = foldText(use.name)
            if folded.hasPrefix(key) {
                starting.append(use)
            } else if folded.split(whereSeparator: { $0 == " " }).contains(where: { $0.hasPrefix(key) }) {
                inside.append(use)
            }
        }
        return starting.sorted(by: alphabetical) + inside.sorted(by: alphabetical)
    }

    /// Every name A to Z, without the excluded names.
    public static func all(_ index: [NameUse], excluding excluded: [String]) -> [NameUse] {
        available(index, excluding: excluded).sorted(by: alphabetical)
    }

    private static func available(_ index: [NameUse], excluding excluded: [String]) -> [NameUse] {
        let excludedKeys = Set(excluded.map { FoldedText($0) })
        return index.filter { !excludedKeys.contains(FoldedText($0.name)) }
    }

    /// The reader's locale order ignoring case and accents, as the web's base-sensitivity collator
    /// orders, with the spelling as tie-break.
    private static func alphabetical(_ a: NameUse, _ b: NameUse) -> Bool {
        let folding: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        let order = a.name.compare(b.name, options: folding, range: nil, locale: .current)
        return order != .orderedSame ? order == .orderedAscending : precedes(a.name, b.name)
    }
}
