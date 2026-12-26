import CrosstuneAnalytics
import CrosstuneDiagnostics
import SwiftUI

extension EnvironmentValues {
    /// Where views report analytics. The app sets the live client at the root of each scene;
    /// previews and tests that set nothing send nowhere.
    @Entry public var analytics: AnalyticsClient = .noop
    /// Where views leave crash-report breadcrumbs. The app sets the live client at the root of
    /// each scene; previews and tests that set nothing record nowhere.
    @Entry public var diagnostics: DiagnosticsClient = .noop
    /// The signed-in account's plan. The app sets it at the root of each scene while a store is
    /// open; nil reads as unknown, which gates nothing.
    @Entry public var plan: PlanModel?
}

extension View {
    /// Reports `screen` as a screen view each time this view appears. Put it on content that
    /// appears once per visit, never on a container whose child swaps from a placeholder. `second`
    /// is the screen of another view a person can switch this one to, while that shows, else nil.
    /// Each switch is reported too.
    func screenView(_ screen: Screen, second: Screen? = nil) -> some View {
        modifier(ScreenViewModifier(screen: second ?? screen))
    }

    /// Reports `screen` as `screenView(_:second:)` does, for content its page can swap out and back
    /// within one visit, as a failed delete does. `visit` is the page's state of whether this
    /// visit has been reported; `stillShown` says, as the content disappears, whether the page
    /// still means to show it, which only leaving the screen does.
    func screenView(_ screen: Screen, visit: Binding<Bool>, stillShown: @escaping () -> Bool) -> some View {
        modifier(ScreenViewModifier(screen: screen, visit: visit, stillShown: stillShown))
    }
}

private struct ScreenViewModifier: ViewModifier {
    let screen: Screen
    var visit: Binding<Bool>?
    var stillShown: (() -> Bool)?
    /// A switch made while another screen covers this one is reported when this one returns.
    @State private var isShown = false
    @Environment(\.analytics) private var analytics
    @Environment(\.diagnostics) private var diagnostics

    func body(content: Content) -> some View {
        content
            .onAppear {
                isShown = true
                if let visit {
                    guard !visit.wrappedValue else { return }
                    visit.wrappedValue = true
                }
                report()
            }
            .onDisappear {
                isShown = false
                if let visit, stillShown?() ?? true { visit.wrappedValue = false }
            }
            .onChange(of: screen) { if isShown { report() } }
    }

    private func report() {
        analytics.screen(screen)
        diagnostics.screen(screen)
    }
}
