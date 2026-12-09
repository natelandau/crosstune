/// The speed and pitch a recording plays at until someone changes them.
package enum PlaybackDefaults {
    /// Normal speed, as a percent.
    package static let speedPercent = 100
    /// The recording's own pitch, in cents.
    package static let pitchCents = 0
}

/// What a tool button shows, and the state its text and tint follow.
package struct ToolCaptionResult: Equatable, Sendable {
    package enum State: Equatable, Sendable {
        case `default`
        case changed
        /// A loop repeats, in the loop color numbered `color`.
        case loop(color: Int)
    }

    package var caption: String
    package var state: State
}

/// Words the text under a tool button: the tool's name at its default, otherwise its value. Call
/// it so every screen words the same tool state the same way.
package enum ToolCaption {
    /// The isolate setting as its tool's caption names it.
    package enum Isolate: String, Sendable { case off, solo, mute }

    package static func speed(percent: Int) -> ToolCaptionResult {
        percent == PlaybackDefaults.speedPercent
            ? ToolCaptionResult(caption: PlayerToolText.speed, state: .default)
            : ToolCaptionResult(caption: PlayerToolText.speedBadge(percent), state: .changed)
    }

    package static func pitch(cents: Int) -> ToolCaptionResult {
        cents == PlaybackDefaults.pitchCents
            ? ToolCaptionResult(caption: PlayerToolText.pitch, state: .default)
            : ToolCaptionResult(caption: PlayerToolText.pitchBadge(cents), state: .changed)
    }

    package static func isolate(_ isolate: Isolate) -> ToolCaptionResult {
        switch isolate {
        case .off: ToolCaptionResult(caption: PlayerToolText.isolate, state: .default)
        case .solo: ToolCaptionResult(caption: PlayerToolText.solo, state: .changed)
        case .mute: ToolCaptionResult(caption: PlayerToolText.mute, state: .changed)
        }
    }

    /// The Loops tool: the repeating loop's name in its color, or the tool's name with none
    /// repeating.
    package static func loops(repeating loop: (name: String, color: Int)?) -> ToolCaptionResult {
        if let loop {
            ToolCaptionResult(caption: loop.name, state: .loop(color: loop.color))
        } else {
            ToolCaptionResult(caption: PlayerToolText.loops, state: .default)
        }
    }
}
