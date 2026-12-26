import CrosstuneVocabulary
import Foundation

/// The words the name editor and its Rename alert show, the same as the web's.
public enum NamesCopy {
    public static let nameLabel = "Name"
    public static let namePlaceholder = "add a name\u{2026}"
    public static let nameHelp = "Press Return or type a comma to add a name."
    /// Where the capsules go while the list holds no names.
    public static let noNames = "No names yet."
    public static let usedBefore = "Used Before"
    public static let matches = "Matches"
    /// The title over every name A to Z, once Show All was chosen.
    public static let allNames = "All Names"
    public static let changeEverywhere = "Change Everywhere"
    public static let changeHereOnly = "Change Here Only"
    public static let cancel = "Cancel"
    /// A capsule's name button, for VoiceOver.
    public static let renameHint = "Opens Rename."
    /// Heard only: why the Name field takes no more names once the list holds the most it can.
    public static let listFull = "No more names fit. Remove names to add another."
    public static let everywhereNote = "Change Everywhere fixes it on all of them."

    /// The last suggestion row, which lists every name A to Z.
    public static func showAllNames(_ count: Int) -> String {
        "Show All \(groupedThousands(count)) Names\u{2026}"
    }

    /// The first suggestion row while the typed text is not a name yet.
    public static func addName(_ text: String) -> String {
        "Add \"\(text)\""
    }

    /// A capsule's remove button, for VoiceOver.
    public static func removeName(_ name: String) -> String {
        "Remove \(name)"
    }

    /// Heard only: the capsule a Backspace in the empty field picked, which a second removes.
    public static func nameSelected(_ name: String) -> String {
        "\(name) selected"
    }

    /// Heard only: the name a removal took out of the list.
    public static func nameRemoved(_ name: String) -> String {
        "\(name) removed"
    }

    public static func renameTitle(_ name: String) -> String {
        "Rename \"\(name)\""
    }

    /// Where a name is used, across every name field of every recording and tune, leaving out a
    /// zero count. Nil when it is used nowhere yet.
    public static func usedOn(recordings: Int, tunes: Int) -> String? {
        var counts: [String] = []
        if recordings > 0 { counts.append(StatsCopy.countRecordings(recordings)) }
        if tunes > 0 { counts.append(StatsCopy.countTunes(tunes)) }
        guard !counts.isEmpty else { return nil }
        return "Used on \(counts.joined(separator: " and "))."
    }

    /// The note while the new spelling is another name already, which Change Everywhere merges into.
    public static func mergeNote(_ name: String) -> String {
        "\(name) is already a name, so Change Everywhere merges the two."
    }
}
