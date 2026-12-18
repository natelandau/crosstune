import Foundation

/// The words the recording page shows: its tabs, and the parts of its Details, whose rows also
/// title each row's editor.
public enum RecordingPageCopy {
    public static let details = "Details"
    public static let listen = "Listen"
    /// The Listen and Details control, for VoiceOver.
    public static let tabs = "Recording page"
    /// The Details' accessible name.
    public static let attributesLabel = "Recording details"

    public static let tune = "Linked Tune"
    public static let players = "Players"
    public static let recorded = "Recorded"
    public static let location = "Location"
    public static let notes = "Notes"
    /// The Source row and its editor's first field.
    public static let source = "Source"
    /// The Source editor's field for the web address the Source row opens.
    public static let link = "Link"
    public static let sourceHelp = "The link is optional. With one, the Source row on the page opens it."

    /// The accessible name of the Source row's button that opens its link: `Open Slippery-Hill`.
    public static func openSource(_ source: String) -> String { "Open \(source)" }

    public static let linkToTune = "Link to Tune…"
    public static let addLocation = "Add Location…"

    /// What a row with no value reads.
    public static let notSet = TuneFieldLabels.notSet
}
