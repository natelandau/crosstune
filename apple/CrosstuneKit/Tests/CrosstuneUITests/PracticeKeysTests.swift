import SwiftUI
import Testing

@testable import CrosstuneUI

@MainActor @Suite struct PracticeKeysTests {
    typealias Case = (String, EventModifiers, Bool, PracticeModel.LoopShortcut?)

    /// Loop keys take no Command, Control, or Option; zoom takes Command or Control and belongs to
    /// the zoom control while loop editing shows, except that Control alone still reaches the model.
    @Test(
        arguments: [
            // Loop keys
            ("n", [], false, .newLoop), ("N", .shift, true, .newLoop), ("[", [], false, .setStart),
            ("]", [], true, .setEnd), ("n", .command, false, nil), ("[", .option, false, nil),
            // Zoom outside loop editing
            ("=", .command, false, .zoomIn), ("+", [.command, .shift], false, .zoomIn),
            ("=", .control, false, .zoomIn), ("-", .command, false, .zoomOut), ("0", .command, false, .fit),
            // Zoom while loop editing: Control only
            ("=", .control, true, .zoomIn), ("-", .control, true, .zoomOut), ("0", .control, true, .fit),
            ("+", [.control, .shift], true, .zoomIn), ("=", .command, true, nil), ("0", .command, true, nil),
            ("=", [.command, .control], true, nil),
            // Not shortcuts
            ("=", [], false, nil), ("-", [], false, nil), ("0", [], false, nil),
            ("=", [.command, .option], false, nil), ("x", .command, false, nil),
        ] as [Case])
    func aKeyPressMapsToItsLoopShortcut(
        characters: String, modifiers: EventModifiers, isEditingLoops: Bool, expected: PracticeModel.LoopShortcut?
    ) {
        let shortcut = PracticeKeys.shortcut(
            characters: characters, modifiers: modifiers, isEditingLoops: isEditingLoops)
        #expect(shortcut == expected)
    }
}
