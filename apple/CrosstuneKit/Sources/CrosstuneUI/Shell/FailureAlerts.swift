import CrosstuneAnalytics
import Observation
import SwiftUI

/// The window's failures that the musician must read, each shown in the system alert until they
/// press OK. The shell owns it, so a failure still shows once the screen that caused it has gone.
///
/// They show one at a time, and wait while a sheet, a dialog, or another alert is up, since the
/// system drops an alert asked for over one.
@MainActor
@Observable
public final class FailureAlerts {
    struct Failure: Identifiable, Equatable {
        let id = UUID()
        let title: String
        let message: String
    }

    /// The failure in the alert now.
    private(set) var shown: Failure?
    private var waiting: [Failure] = []

    var hasNext: Bool { shown == nil && !waiting.isEmpty }

    public init() {}

    /// Asks for an alert. A failure that says the same as one the musician has still to close, such
    /// as a save tried again by itself, adds nothing.
    /// - Parameter title: For a result that is not a plain failure.
    func report(_ message: String, title: String = CatalogModel.actionFailed) {
        let isRepeat = ([shown].compactMap(\.self) + waiting).contains { $0.title == title && $0.message == message }
        guard !isRepeat else { return }
        waiting.append(Failure(title: title, message: message))
    }

    /// Puts the next failure in the alert, unless one is there.
    func showNext() {
        guard hasNext else { return }
        shown = waiting.removeFirst()
    }

    func close() {
        shown = nil
    }
}

extension View {
    /// Shows the window's failures over this view. Put it on the shell once, inside the covers it
    /// supplies.
    func showsFailureAlerts(_ failures: FailureAlerts) -> some View {
        modifier(FailureAlertPresenter(failures: failures))
    }
}

private struct FailureAlertPresenter: ViewModifier {
    let failures: FailureAlerts

    @Environment(\.openSheets) private var openSheets

    func body(content: Content) -> some View {
        let canShowNext = failures.hasNext && openSheets?.isCovered != true
        content
            .coversShell(failures.shown != nil)
            .alert(
                failures.shown?.title ?? "",
                item: Binding {
                    failures.shown
                } set: { next in
                    if next == nil { failures.close() }
                }
            ) { _ in
            } message: { failure in
                // A message can name a tune.
                Text(failure.message).contentMask()
            }
            .onChange(of: canShowNext, initial: true) {
                if canShowNext { failures.showNext() }
            }
    }
}
