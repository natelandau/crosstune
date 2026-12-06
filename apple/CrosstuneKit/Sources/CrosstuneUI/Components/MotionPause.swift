import CrosstuneDesign
import OSLog
import SwiftUI

private let motionLogger = Logger(subsystem: "app.crosstune.Crosstune", category: "motion")

/// Waits `duration` before the next step of a motion that runs in steps. Call it from a view's
/// task, so the steps stop when the view leaves the screen. False when the task was cancelled
/// first, so the step should not run.
func motionPause(for duration: Duration) async -> Bool {
    do {
        try await Task.sleep(for: duration)
        return true
    } catch is CancellationError {
        return false
    } catch {
        motionLogger.error("A motion's wait of \(duration) failed with \(error); expected CancellationError")
        return false
    }
}

/// Waits until `deadline` before the next step of a motion that runs in steps. Use it over
/// `motionPause(for:)` when every step keeps to a schedule from one start, so a late step never
/// delays the ones after it. False when the task was cancelled first.
func motionPause(until deadline: ContinuousClock.Instant) async -> Bool {
    do {
        try await Task.sleep(until: deadline, clock: .continuous)
        return true
    } catch is CancellationError {
        return false
    } catch {
        motionLogger.error(
            "A motion's wait until \(String(describing: deadline)) failed with \(error); expected CancellationError")
        return false
    }
}

/// Makes `changes` with `animation` and waits for the animation to finish before the next step of
/// a motion that runs in steps. False when the task was cancelled meanwhile, so the step should
/// not run.
@MainActor
func animateToEnd(_ animation: Animation, _ changes: () -> Void) async -> Bool {
    await withCheckedContinuation { continuation in
        withAnimation(animation, completionCriteria: .logicallyComplete, changes) { continuation.resume() }
    }
    return !Task.isCancelled
}

extension View {
    /// Runs `action` once the navigation transition that brought the view on screen has settled,
    /// each time the view appears and each time `id` changes, for a motion that must not play
    /// under the transition, such as a tip, an empty state's entrance, or a pulse. A view that
    /// leaves first never runs it.
    func afterNavigationSettles(
        id: some Equatable = true, perform action: @escaping @MainActor () async -> Void
    ) -> some View {
        task(id: id) {
            guard await motionPause(for: Motion.navigationSettleDelay) else { return }
            await action()
        }
    }
}
