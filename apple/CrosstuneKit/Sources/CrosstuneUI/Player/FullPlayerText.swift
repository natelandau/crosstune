import CrosstuneVocabulary

/// Words the full player and the player's bar show.
public enum FullPlayerText {
    public static let openRecording = "Open Recording"
    /// The chevron that lowers the full player to the bar, which leaves playback as it is.
    public static let hidePlayer = "Hide Player"

    /// Where a list or tune page source is: "Session set · 2 of 5", "Kitchen Girl · 2 of 4".
    public static func position(sourceName: String, position: Int, count: Int) -> String {
        "\(sourceName) \u{B7} \(groupedThousands(position)) of \(groupedThousands(count))"
    }

    /// The line under the title: what the item is, then when a recording was played, then the
    /// tune's `key`. Nil when there is none of these.
    public static func kindLine(_ item: PlayerItem, key: String?) -> String? {
        let parts =
            if let recording = item.recording {
                [RecordingText.recording, RecordingText.date(recording), key]
            } else {
                [item.link?.providerName, key]
            }
        let shown = parts.compactMap(\.self)
        return shown.isEmpty ? nil : shown.joined(separator: " \u{B7} ")
    }
}
