import CrosstuneDesign
import CrosstuneVocabulary

/// The player's tools that open a panel: Speed, Pitch, and Isolate. Loops edits in place
/// instead, so it is no panel.
enum PracticeTool: String, CaseIterable, Identifiable, Sendable {
    case speed
    case pitch
    case isolate

    var id: Self { self }

    var name: String {
        switch self {
        case .speed: PlayerToolText.speed
        case .pitch: PlayerToolText.pitch
        case .isolate: PlayerToolText.isolate
        }
    }

    var systemImage: String {
        switch self {
        case .speed: "gauge.with.dots.needle.33percent"
        case .pitch: "tuningfork"
        case .isolate: "waveform"
        }
    }

    /// The Loops tool's glyph, beside the panel tools in the tool row.
    static let loopsSystemImage = "repeat"
}

extension ToolCaption.Isolate {
    /// The isolate setting as its tool's caption names it: off at its default, else its effect.
    init(_ setting: IsolateSetting) {
        if setting.isDefault {
            self = .off
        } else {
            self = setting.effect == .mute ? .mute : .solo
        }
    }
}
