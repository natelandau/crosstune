import CrosstuneDesign
import CrosstuneRecordingActivity

/// Words the recording screen's waveform, loop editing, and loops show.
public enum PracticeText {
    public static let loopLimit = "This recording has 100 loops."
    public static let noRoom = "No room for a loop here."
    public static let newLoop = "New Loop"
    public static let previousLoop = "Previous Loop"
    public static let nextLoop = "Next Loop"
    public static let loopCreated = "Loop created"
    public static let deleteLoop = "Delete Loop"
    public static let noLoop = "No loop"
    /// The loop switcher's label when the recording has no loops.
    public static let noLoopsYet = "No loops yet"
    /// Leaves loop editing for Listen.
    public static let done = "Done"
    public static let rename = "Rename"
    public static let loopName = "Loop name"
    public static let suggestions = "Suggestions"
    public static let loops = PlayerToolText.loops
    /// A loop repeating, as the walkthrough drawings of the player label it.
    public static let loopOn = "Loop on"
    public static let waveform = "Waveform"
    public static let loopStart = "Loop start"
    public static let loopEnd = "Loop end"
    public static let loopNotSaved = "The loop could not be saved."

    /// The default name of an unlabeled loop, from its offset into the trim as `m:ss`.
    static func loopName(_ time: String) -> String { "Loop \(time)" }

    /// `Repeating B part`, the line above the transport while a loop repeats, and the badge on
    /// the player bar that opens the recording screen.
    public static func repeating(_ name: String) -> String { "Repeating \(name)" }

    /// `Stopped repeating B part`, announced when a mark or the Repeating line's button stops the
    /// loop, since the line it was read from goes away.
    static func stoppedRepeating(_ name: String) -> String { "Stopped repeating \(name)" }

    /// `B part selected`, announced when a tap, Previous, or Next lands on a loop.
    public static func loopSelected(_ name: String) -> String { "\(name) selected" }

    /// `The playhead is in B part.`, why New loop is off inside a loop.
    public static func insideLoop(_ name: String) -> String { "The playhead is in \(name)." }

    /// `0:42 of 3:10`, the playhead's place on the trimmed timeline.
    static func position(_ ms: Int64, of lengthMs: Int64) -> String {
        "\(RecordingActivityText.duration(of: ms)) of \(RecordingActivityText.duration(of: lengthMs))"
    }

    /// `Loop start 0:05.0, length 0:04.5, loop end 0:09.5`, what VoiceOver reads for loop mode's
    /// times row.
    static func loopTimes(start: String, length: String, end: String) -> String {
        "\(loopStart) \(start), length \(length), loop end \(end)"
    }

    /// `B part start, 0:58.3`, a handle's place on the trimmed timeline to the tenth of a second.
    static func handle(_ name: String, edge: String, time: String) -> String {
        "\(name) \(edge), \(time)"
    }
}
