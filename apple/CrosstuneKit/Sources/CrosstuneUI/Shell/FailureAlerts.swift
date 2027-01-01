import CrosstuneAnalytics
import Observation
import SwiftUI

/// The window's failures that the musician must read, each shown in the system alert until they
/// press OK. The shell owns it, so a failure still shows once the screen that caused it has gone.
///
/// They show one at a time, and wait while a sheet, a dialog, or another alert is up, since the
/// system drops an alert asked for over one. One that it still drops waits again, so only OK ends
/// a failure.
@MainActor
@Observable
public final class FailureAlerts {
    struct Failure: Identifiable, Equatable {
        let id = UUID()
        let title: String
        let message: String
    }

    /// The failures the musician has still to close, the oldest first.
    private var unread: [Failure] = []
    private var isShowing = false

    /// The failure in the alert now.
    var shown: Failure? { isShowing ? unread.first : nil }

    var hasNext: Bool { !isShowing && !unread.isEmpty }

    public init() {}

    /// Asks for an alert. A failure that says the same as one the musician has still to close, such
    /// as a save tried again by itself, adds nothing.
    /// - Parameter title: For a result that is not a plain failure.
    func report(_ message: String, title: String = CatalogModel.actionFailed) {
        guard !unread.contains(where: { $0.title == title && $0.message == message }) else { return }
        unread.append(Failure(title: title, message: message))
    }

    /// Puts the next failure in the alert, unless one is there.
    func showNext() {
        if hasNext { isShowing = true }
    }

    /// The musician pressed OK.
    func close(_ failure: Failure) {
        if shown?.id == failure.id { isShowing = false }
        // The system can report the alert gone before the press.
        unread.removeAll { $0.id == failure.id }
    }

    /// The alert went, or never came, with no press of OK.
    func showAgain() {
        isShowing = false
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
    @State private var window = PresentingWindow()

    func body(content: Content) -> some View {
        let canShowNext = failures.hasNext && openSheets?.isCovered != true
        content
            .coversShell(failures.shown != nil)
            .alert(
                failures.shown?.title ?? "",
                item: Binding {
                    failures.shown
                } set: { next in
                    if next == nil { failures.showAgain() }
                }
            ) { failure in
                Button(Self.ok) { failures.close(failure) }
            } message: { failure in
                // A message can name a tune.
                Text(failure.message).contentMask()
            }
            .background(PresentationProbe(window: window).accessibilityHidden(true))
            .task(id: canShowNext) {
                guard canShowNext else { return }
                // The covers miss a menu, and a sheet or an alert on its way in or out. The wait
                // comes first, since the system drops an alert asked for as another closes.
                repeat {
                    guard (try? await Task.sleep(for: Self.recheck)) != nil else { return }
                } while !window.isFree
                failures.showNext()
            }
            .task(id: failures.shown?.id) {
                guard failures.shown != nil else { return }
                // What is over the window can be a sheet that the alert was dropped for, so this
                // reads until the window is free. The press of OK ends the task first.
                repeat {
                    guard (try? await Task.sleep(for: Self.arrival)) != nil else { return }
                } while !window.isFree
                failures.showAgain()
            }
    }

    private static let ok = "OK"
    /// How often a window with something over it is read again, since no event tells when it is free.
    private static let recheck: Duration = .milliseconds(200)
    /// Long enough for an alert to be on screen once asked for.
    private static let arrival: Duration = .seconds(1)
}

/// The window an alert shows in, and whether the system can present one there now.
@MainActor
private final class PresentingWindow {
    #if os(macOS)
        weak var view: NSView?

        var isFree: Bool {
            guard let window = view?.window else { return false }
            return window.attachedSheet == nil
        }
    #else
        weak var view: UIView?

        var isFree: Bool {
            guard let root = view?.window?.rootViewController else { return false }
            return root.presentedViewController == nil
        }
    #endif
}

/// An empty view that hands over the window it is in.
private struct PresentationProbe {
    let window: PresentingWindow
}

#if os(macOS)
    extension PresentationProbe: NSViewRepresentable {
        func makeNSView(context: Context) -> NSView {
            let view = NSView()
            window.view = view
            return view
        }

        func updateNSView(_ view: NSView, context: Context) {}
    }
#else
    extension PresentationProbe: UIViewRepresentable {
        func makeUIView(context: Context) -> UIView {
            let view = UIView()
            view.isUserInteractionEnabled = false
            window.view = view
            return view
        }

        func updateUIView(_ view: UIView, context: Context) {}
    }
#endif
