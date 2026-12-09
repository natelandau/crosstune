/// The player's tool names and values, shared by every screen that shows a tool.
package enum PlayerToolText {
    package static let speed = "Speed"
    package static let pitch = "Pitch"
    package static let isolate = "Isolate"
    package static let loops = "Loops"
    package static let airPlay = "AirPlay"
    package static let solo = "Solo"
    package static let mute = "Mute"

    /// `Stop repeating and play the whole recording`, the accessible name of the button that ends a loop.
    package static let stopRepeating = "Stop repeating and play the whole recording"

    /// `Repeat B part`: the play button paused with a loop selected, a loop's mark, and the
    /// player bar's control that stops the loop repeating.
    package static func repeatLoop(_ name: String) -> String { "Repeat \(name)" }

    /// `Stop repeating B part`, the accessible name of the repeating loop's mark.
    package static func stopRepeatingLoop(_ name: String) -> String { "Stop repeating \(name)" }

    /// `75%`, shown only away from the 100% default.
    package static func speedBadge(_ percent: Int) -> String {
        "\(percent)%"
    }

    /// Semitones with a sign, whole when the cents make whole semitones (`+2`, `−1`), else to a
    /// tenth rounded away from zero, never less than a tenth for any shift (`+0.1`, `−2.1`). The
    /// minus is the true minus, U+2212. Integer tenths keep 205 cents at 2.1 rather than at
    /// whatever 2.05 is stored as.
    package static func pitchBadge(_ cents: Int) -> String {
        let magnitude = abs(cents)
        let sign = cents < 0 ? "\u{2212}" : "+"
        if magnitude % 100 == 0 { return "\(sign)\(magnitude / 100)" }
        let tenths = max(1, (magnitude + 5) / 10)
        return "\(sign)\(tenths / 10).\(tenths % 10)"
    }
}
