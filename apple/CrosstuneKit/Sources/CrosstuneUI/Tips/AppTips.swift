import CrosstuneAnalytics
import OSLog
import SwiftUI
import TipKit

/// A one-time tip on iPhone and iPad. TipKit decides when it shows; ``AppTipView`` draws it with
/// the app's own motion.
protocol AppTip: Tip {
    static var name: AppTipName { get }
    static var title: String { get }
    /// The line under the title, or nil for a tip whose title says it all.
    static var message: String? { get }
    static var systemImage: String { get }
}

extension AppTip {
    var id: String { Self.name.rawValue }
    var title: Text { Text(Self.title) }
    var message: Text? { Self.message.map { Text($0) } }
    var image: Image? { Image(systemName: Self.systemImage) }
}

/// The tips, what unlocks each, and the one shared rule that keeps them apart.
public enum AppTips {
    private static let logger = Logger(subsystem: "app.crosstune.Crosstune", category: "tips")

    /// The value of ``tipOnScreen`` while no tip shows.
    nonisolated static let noTip = ""

    /// The name of the tip on screen, or ``noTip``. Every tip's rule reads it, so a tip never
    /// shows beside another. Transient, so a tip on screen as the app quit never holds back the
    /// next launch's.
    @Parameter(.transient) static var tipOnScreen: String = noTip

    /// Loads the tips' saved state. Call it once at launch, before any view shows, so a tip can
    /// show and an action can unlock one.
    public static func configure() {
        do {
            try Tips.configure()
        } catch {
            logger.error("TipKit did not load its saved state, so no tip shows: \(error)")
            return
        }
        endShownTips(in: .standard) { tip($0).invalidate(reason: .displayCountExceeded) }
    }

    /// The defaults key of the tips that have been on screen.
    static let shownKey = "tips.shown"

    /// Records that `name` is on screen, before anything can end the app. A tip shows once, and
    /// TipKit counts a display only for its own views, so the record is what ends it at the next
    /// launch if the app quits while it shows.
    static func recordShown(_ name: AppTipName, in defaults: UserDefaults) {
        let shown = Set(defaults.stringArray(forKey: shownKey) ?? []).union([name.rawValue])
        defaults.set(shown.sorted(), forKey: shownKey)
    }

    /// Ends each tip ``recordShown(_:in:)`` recorded, through `invalidate`.
    static func endShownTips(in defaults: UserDefaults, invalidate: (AppTipName) -> Void) {
        for rawValue in defaults.stringArray(forKey: shownKey) ?? [] {
            guard let name = AppTipName(rawValue: rawValue) else {
                logger.error("A recorded tip \(rawValue) names no tip; expected an AppTipName")
                continue
            }
            invalidate(name)
        }
    }

    /// Whether `name` may take the screen while `onScreen` holds it: only when no tip or the same
    /// tip does, so a tip never shows beside another.
    nonisolated static func canClaim(_ name: AppTipName, onScreen: String) -> Bool {
        onScreen == noTip || onScreen == name.rawValue
    }

    /// The tip `name` names.
    static func tip(_ name: AppTipName) -> any AppTip {
        switch name {
        case .tuneActions: TuneActionsTip()
        case .listOrder: ListOrderTip()
        case .loops: LoopsTip()
        case .archivedTunes: ArchivedTunesTip()
        case .tuneDetails: TuneDetailsTip()
        case .recordingActions: RecordingActionsTip()
        }
    }

    /// The event the action that unlocks `name` donates, or nil for a tip that shows the first
    /// time its view is on screen.
    static func unlockEvent(for name: AppTipName) -> Tips.Event<Tips.EmptyDonation>? {
        switch name {
        case .tuneActions: TuneActionsTip.unlocked
        case .listOrder: ListOrderTip.unlocked
        case .archivedTunes: ArchivedTunesTip.unlocked
        case .recordingActions: RecordingActionsTip.unlocked
        case .loops, .tuneDetails: nil
        }
    }

    /// The rule every tip shares: no other tip is on screen.
    fileprivate static func aloneOnScreen(_ name: AppTipName) -> Tips.Rule {
        let own = name.rawValue
        let none = noTip
        return #Rule(Self.$tipOnScreen) { $0 == none || $0 == own }
    }

    /// The rule of a tip that waits for an action taken after this version is installed.
    fileprivate static func unlocked(by event: Tips.Event<Tips.EmptyDonation>) -> Tips.Rule {
        #Rule(event) { $0.donations.count > 0 }
    }
}

/// The first tune is added: a row swipes to Edit and Archive.
struct TuneActionsTip: AppTip {
    static let name = AppTipName.tuneActions
    static let unlocked = Tips.Event(id: "tip.tuneActions.unlocked")
    static let title = "Swipe for more"
    static let message: String? = "Swipe a tune to the left to edit or archive it."
    static let systemImage = "arrow.left"

    var rules: [Rule] { [AppTips.unlocked(by: Self.unlocked), AppTips.aloneOnScreen(Self.name)] }
}

/// A list first holds two tunes: its rows reorder by dragging.
struct ListOrderTip: AppTip {
    static let name = AppTipName.listOrder
    static let unlocked = Tips.Event(id: "tip.listOrder.unlocked")
    static let title = "Change the order"
    static let message: String? = "Press and hold a tune, then drag it to a new place."
    static let systemImage = "arrow.up.arrow.down"

    var rules: [Rule] { [AppTips.unlocked(by: Self.unlocked), AppTips.aloneOnScreen(Self.name)] }
}

/// How New Loop makes a loop. Loop mode's empty waveform shows its line while the recording has
/// no loops; the tip itself shows over loop mode's stage once a loop exists.
struct LoopsTip: AppTip {
    static let name = AppTipName.loops
    static let title = "Make a loop"
    static let touchLine = "Scroll the waveform to where the loop starts, then tap \(PracticeText.newLoop)."
    static let pointerLine = "Scroll the waveform to where the loop starts, then click \(PracticeText.newLoop)."
    #if os(macOS)
        static let line = pointerLine
    #else
        static let line = touchLine
    #endif
    static let message: String? = line
    static let systemImage = "repeat"
    /// How many times New Loop pulses as the tip shows, as on the web.
    static let pulseRepeats = 2

    var rules: [Rule] { [AppTips.aloneOnScreen(Self.name)] }
}

/// The first tune is archived: the catalog hides it until the filters show it.
struct ArchivedTunesTip: AppTip {
    static let name = AppTipName.archivedTunes
    static let unlocked = Tips.Event(id: "tip.archivedTunes.unlocked")
    static let title = "Archived tunes are hidden"
    static let message: String? = "To see them again, turn on \(CatalogFilterSheet.showArchived) in the filters."
    static let systemImage = "archivebox"

    var rules: [Rule] { [AppTips.unlocked(by: Self.unlocked), AppTips.aloneOnScreen(Self.name)] }
}

/// A tune page first opens: status, type, and tunings change from the buttons under the title.
struct TuneDetailsTip: AppTip {
    static let name = AppTipName.tuneDetails
    #if os(macOS)
        static let title = "Click a detail to change it."
    #else
        static let title = "Tap a detail to change it."
    #endif
    static let message: String? = nil
    static let systemImage = "slider.horizontal.3"

    var rules: [Rule] { [AppTips.aloneOnScreen(Self.name)] }
}

/// A first recording or link is added to a tune: its row swipes both ways. Touch only: the Mac
/// shows the row's actions on hover, so no Mac screen claims this tip.
struct RecordingActionsTip: AppTip {
    static let name = AppTipName.recordingActions
    static let unlocked = Tips.Event(id: "tip.recordingActions.unlocked")
    static let title = "Swipe for more"
    static let message: String? =
        "Swipe a recording or link to the left to remove or share it, or to the right to play it first."
    static let systemImage = "arrow.left.arrow.right"

    var rules: [Rule] { [AppTips.unlocked(by: Self.unlocked), AppTips.aloneOnScreen(Self.name)] }
}
