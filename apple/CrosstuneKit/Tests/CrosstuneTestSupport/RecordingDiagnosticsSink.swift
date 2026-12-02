import CrosstuneAnalytics
@_spi(Testing) import CrosstuneDiagnostics
import Synchronization

/// Diagnostics that keeps every report, screen, event, warning, and server error it gets, in order, for a test to read back. A
/// test makes its own and hands `client` to the code under test.
@_spi(Testing) public final class RecordingDiagnosticsSink: DiagnosticsSink {
    private struct State {
        var reports: [(area: DiagnosticArea, error: any Error)] = []
        var screens: [Screen] = []
        var events: [DiagnosticEvent] = []
        var warnings: [DiagnosticWarning] = []
        var serverErrors: [ServerErrorNote] = []
    }

    private let state = Mutex(State())

    public init() {}

    /// A client that sends to this recorder.
    public var client: DiagnosticsClient { DiagnosticsClient(sink: self) }

    public var reports: [(area: DiagnosticArea, error: any Error)] { state.withLock { $0.reports } }
    public var screens: [Screen] { state.withLock { $0.screens } }
    public var events: [DiagnosticEvent] { state.withLock { $0.events } }
    public var warnings: [DiagnosticWarning] { state.withLock { $0.warnings } }
    public var serverErrors: [ServerErrorNote] { state.withLock { $0.serverErrors } }

    public func report(_ error: any Error, area: DiagnosticArea) {
        state.withLock { $0.reports.append((area, error)) }
    }

    public func breadcrumb(screen: Screen) {
        state.withLock { $0.screens.append(screen) }
    }

    public func breadcrumb(event: DiagnosticEvent) {
        state.withLock { $0.events.append(event) }
    }

    public func warn(_ warning: DiagnosticWarning) {
        state.withLock { $0.warnings.append(warning) }
    }

    public func breadcrumb(serverError status: Int, traceID: String?) {
        state.withLock { $0.serverErrors.append(ServerErrorNote(status: status, traceID: traceID)) }
    }
}
