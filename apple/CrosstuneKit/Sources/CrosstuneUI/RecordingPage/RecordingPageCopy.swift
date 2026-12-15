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

    public static let linkToTune = "Link to Tune…"
    public static let addLocation = "Add Location…"

    /// What a row with no value reads.
    public static let notSet = TuneFieldLabels.notSet
}
