import CrosstuneAnalytics
@_spi(Testing) import CrosstuneTestSupport
import Foundation
import Sentry
import Testing

@testable @_spi(Testing) import CrosstuneDiagnostics

@MainActor
@Test func blankDSNIsNoop() {
    #expect(Diagnostics.start(dsn: nil).isNoop)
    #expect(Diagnostics.start(dsn: "").isNoop)
    #expect(Diagnostics.start(dsn: "  \n").isNoop)
}

@Test func clientForwardsReportsAndScreens() {
    let sink = RecordingDiagnosticsSink()
    let client = sink.client

    client.report(URLError(.badServerResponse), area: .sync)
    client.screen(.tune)

    #expect(sink.reports.count == 1)
    #expect(sink.reports.first?.area == .sync)
    #expect((sink.reports.first?.error as? URLError)?.code == .badServerResponse)
    #expect(sink.screens == [.tune])
}

@Test func clientForwardsEvents() {
    let sink = RecordingDiagnosticsSink()

    sink.client.note(.sceneBackground)
    sink.client.note(.playerClosed)

    #expect(sink.events == [.sceneBackground, .playerClosed])
}

@Test func clientForwardsWarnings() {
    let sink = RecordingDiagnosticsSink()

    sink.client.warn(.cascadedRowsCut(table: "tunes", rowID: "t1", count: 2002))

    #expect(sink.warnings == [.cascadedRowsCut(table: "tunes", rowID: "t1", count: 2002)])
}

@Test(arguments: [
    (500, "abc" as String?, "API 500, trace abc"),
    (503, nil, "API 503"),
])
func aServerErrorIsABreadcrumbNamingTheStatusAndTrace(status: Int, traceID: String?, message: String) {
    let crumb = SentrySink.breadcrumb(serverError: status, traceID: traceID)

    #expect(crumb.category == "api")
    #expect(crumb.level == .error)
    #expect(crumb.message == message)
}

@Test func aCascadedRowsCutGoesToSentryAsAWarningNamingTheRowAndCount() {
    let event = SentrySink.event(for: .cascadedRowsCut(table: "tunes", rowID: "t1", count: 2002))

    #expect(event.level == .warning)
    #expect(event.message?.formatted == "sync: cascaded rows cut")
    #expect(event.extra?["table"] as? String == "tunes")
    #expect(event.extra?["id"] as? String == "t1")
    #expect(event.extra?["count"] as? Int == 2002)
    #expect(event.tags?["area"] == DiagnosticArea.sync.rawValue)
}

@Test func scenesFileAsAppLifecycleAndThePlayersMomentsAsPlayer() {
    #expect(DiagnosticEvent.sceneBackground.category == "app.lifecycle")
    #expect(DiagnosticEvent.playbackEnded.category == "player")
}

@Test func redactsQueriesAndFragments() {
    #expect(
        redactingURLQueries("PUT https://r2.example/a/b.m4a?X-Amz-Signature=abc failed")
            == "PUT https://r2.example/a/b.m4a?… failed")
    #expect(redactingURLQueries("https://x.example/p#frag") == "https://x.example/p#…")
    #expect(redactingURLQueries("https://x.example/p?a=1#frag") == "https://x.example/p?…")
    #expect(redactingURLQueries("Index out of range") == "Index out of range")
}

/// A session carries the install ID, start time, and duration: usage data, not a crash report.
@Test func sessionsAreOff() {
    let options = Options()
    SentrySink.configure(options, dsn: "https://key@o0.ingest.sentry.io/0")
    #expect(options.enableAutoSessionTracking == false)
    #expect(options.sendDefaultPii == false)
}
