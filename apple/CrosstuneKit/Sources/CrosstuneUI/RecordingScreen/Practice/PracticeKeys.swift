import CrosstuneDesign
import SwiftUI

/// The recording screen's keys while it holds the keyboard and no field does: Space plays and
/// pauses; the arrows move the playhead a second (five with Shift), unless a focused handle
/// takes them; `[` and `]` set the selected loop's edges at the playhead; N adds a loop; Delete
/// removes the selected loop and Return names it; Command or Control with `=`, `-`, and `0` zooms
/// in and out and fits, where loop editing's zoom control does not own those keys. In Listen each
/// of these opens loop editing first. Escape cancels a name field, then closes an open tool's
/// popover, then leaves loop editing, then stops a repeating loop, then closes the screen. Every
/// key but Escape is off while a name field is being typed in, and a focused slider or button
/// keeps these keys too. While the screen cannot be used yet, only Escape works.
struct PracticeKeys: ViewModifier {
    let model: PracticeModel
    let isBlocked: Bool
    /// Delete removed the selected loop.
    let onDeleted: () -> Void
    let onClose: () -> Void

    /// The loop shortcut a key press means, or nil for none. Loop keys take no Command, Control, or
    /// Option; zoom takes Command or Control. While loop editing shows, the zoom control owns the
    /// Command zoom keys, so only Control without Command maps here, and Command never fires twice.
    static func shortcut(
        characters: String, modifiers: EventModifiers, isEditingLoops: Bool
    ) -> PracticeModel.LoopShortcut? {
        if modifiers.isDisjoint(with: .otherCommand) {
            switch characters {
            case "[": return .setStart
            case "]": return .setEnd
            case "n", "N": return .newLoop
            default: return nil
            }
        }
        let zoomModifiers: EventModifiers = isEditingLoops ? .control : [.command, .control]
        guard !modifiers.contains(.option), !modifiers.isDisjoint(with: zoomModifiers),
            !(isEditingLoops && modifiers.contains(.command))
        else { return nil }
        switch characters {
        case "+", "=": return .zoomIn
        case "-": return .zoomOut
        case "0": return .fit
        default: return nil
        }
    }

    private var isReady: Bool { !isBlocked && model.isLoaded && !TextEntry.isActive }

    func body(content: Content) -> some View {
        content
            .onKeyPress(.space, phases: .down) { _ in
                guard isReady else { return .ignored }
                model.togglePlay()
                return .handled
            }
            .onKeyPress(characters: CharacterSet(charactersIn: "nN[]+=-0"), phases: .down) { press in
                guard isReady,
                    let shortcut = Self.shortcut(
                        characters: press.characters, modifiers: press.modifiers, isEditingLoops: model.isEditingLoops)
                else { return .ignored }
                return model.perform(shortcut) ? .handled : .ignored
            }
            .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
                guard isReady, press.modifiers.isDisjoint(with: .otherCommand) else { return .ignored }
                let step = press.modifiers.contains(.shift) ? PracticeModel.arrowLargeStepMs : PracticeModel.arrowStepMs
                model.seek(byMs: press.key == .leftArrow ? -step : step)
                return .handled
            }
            .onKeyPress(keys: [.delete, .deleteForward], phases: .down) { press in
                guard isReady, press.modifiers.isDisjoint(with: .otherCommand) else { return .ignored }
                guard model.perform(.delete) else { return .ignored }
                onDeleted()
                return .handled
            }
            .onKeyPress(.return, phases: .down) { _ in
                guard !isBlocked, !TextEntry.isActive else { return .ignored }
                return model.perform(.rename) ? .handled : .ignored
            }
            .onKeyPress(.escape, phases: .down) { _ in
                model.escape(orClose: onClose)
                return .handled
            }
            #if os(macOS)
                // Escape can reach the window as its cancel command rather than as a key press.
                .onExitCommand { model.escape(orClose: onClose) }
            #endif
    }
}
