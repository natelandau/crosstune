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

    public init(name: String, recordings: Int, tunes: Int, lastUsedAt: Date) {
        self.name = name
        self.recordings = recordings
        self.tunes = tunes
        self.lastUsedAt = lastUsedAt
    }
}

/// The shared list of names behind the name editor's suggestions and the rename command.
public enum NameIndex {
    /// Every name on a live recording, tune composer, or learned-from, grouped by fold. A tune
    /// counts once for a name, whether it is the composer or learned from. `lastUsedAt` is the
    /// newest `updatedAt` of a row holding the name.
    public static func build(recordings: [Recording], tunes: [Tune], userTunes: [UserTune]) -> [NameUse] {
        struct Mention {
            var name: String
            var recordingID: String?
            var tuneID: String?
            var usedAt: Timestamp
        }
        var mentions: [Mention] = []
        for recording in recordings where recording.deletedAt == nil {
            for name in recording.playerNames {
                mentions.append(Mention(name: name, recordingID: recording.id, usedAt: recording.updatedAt))
            }
        }
        for tune in tunes where tune.deletedAt == nil {
            for name in tune.composerNames {
                mentions.append(Mention(name: name, tuneID: tune.id, usedAt: tune.updatedAt))
            }
        }
        for userTune in userTunes where userTune.deletedAt == nil {
            for name in userTune.learnedFromNames {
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

    /// The names that read as the query from their start or from any word start on, so a query of
    /// several words such as "jarrell smith" finds "Tommy Jarrell Smith". Names whose own start
    /// matches come first, then the rest, each A to Z, without the excluded names.
    public static func matches(_ index: [NameUse], query: String, excluding excluded: [String]) -> [NameUse] {
        // Stored names hold single spaces, so the query's runs of whitespace collapse to match.
        let key = foldText(query).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !key.isEmpty else { return [] }
        var starting: [NameUse] = []
        var inside: [NameUse] = []
        for use in available(index, excluding: excluded) {
            let folded = foldText(use.name)
            if folded.hasPrefix(key) {
                starting.append(use)
            } else if folded.indices.contains(where: { index in
                folded[index] == " " && folded[folded.index(after: index)...].hasPrefix(key)
            }) {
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
