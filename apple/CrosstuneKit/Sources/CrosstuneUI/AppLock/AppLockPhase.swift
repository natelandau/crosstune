import SwiftUI

/// The scene phase the app reads beneath the lock screen.
enum AppLockPhase {
    /// `phase`, or the background while the app is locked, so everything that waits for a window
    /// in front (a widget's request, the tuner, a prompt) waits for the unlock too.
    nonisolated static func beneath(_ phase: ScenePhase, isLocked: Bool) -> ScenePhase {
        isLocked ? .background : phase
    }
}
