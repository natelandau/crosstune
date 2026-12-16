import Foundation

/// The words the name editor and its Rename alert show, the same as the web's.
public enum NamesCopy {
    public static let nameLabel = "Name"
    public static let namePlaceholder = "add a name\u{2026}"
    public static let nameHelp = "Press Return or type a comma to add a name."
    public static let usedBefore = "Used Before"
    public static let matches = "Matches"
    public static let changeEverywhere = "Change Everywhere"
    public static let changeHereOnly = "Change Here Only"
    public static let cancel = "Cancel"
    public static let everywhereNote = "Change Everywhere fixes it on all of them."

    /// The last suggestion row, which lists every name A to Z.
    public static func showAllNames(_ count: Int) -> String {
        "Show All \(count) Names\u{2026}"
    }

    /// The first suggestion row while the typed text is not a name yet.
    public static func addName(_ text: String) -> String {
        "Add \"\(text)\""
    }

    /// A capsule's remove button, for VoiceOver.
    public static func removeName(_ name: String) -> String {
        "Remove \(name)"
    }

    public static func renameTitle(_ name: String) -> String {
        "Rename \"\(name)\""
    }

    /// Where a name is used, across every name field of every recording and tune.
    public static func usedOn(recordings: Int, tunes: Int) -> String {
        let recordingWord = recordings == 1 ? "recording" : "recordings"
        let tuneWord = tunes == 1 ? "tune" : "tunes"
        return "Used on \(recordings) \(recordingWord) and \(tunes) \(tuneWord)."
    }

    /// The note while the new spelling is another name already, which Change Everywhere merges into.
    public static func mergeNote(_ name: String) -> String {
        "\(name) is already a name, so Change Everywhere merges the two."
    }
}
