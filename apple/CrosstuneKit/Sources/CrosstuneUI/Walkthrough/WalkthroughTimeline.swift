/// When each beat of a walkthrough illustration starts, as offsets from the page appearing.
/// Pure, so a view reads its beat from elapsed time and a test needs no clock.
///
/// The offsets are each illustration's choreography, not shared motion values, so they live here
/// rather than in `Motion`: change a page's beats in this file alone.
struct WalkthroughTimeline: Equatable, Sendable {
    let steps: [Duration]

    /// The number of steps whose offset has passed.
    func step(at elapsed: Duration) -> Int {
        steps.count { $0 <= elapsed }
    }

    static let keyAndTuning = WalkthroughTimeline(steps: [
        .milliseconds(800), .milliseconds(2100), .milliseconds(3400), .milliseconds(4700),
    ])

    /// Recording starts, recording stops, then the linked tune is chosen.
    static let recording = WalkthroughTimeline(steps: [
        .milliseconds(900), .milliseconds(4200), .milliseconds(6000),
    ])

    /// The three controls rise in, then speed, pitch, and the loop.
    static let practice = WalkthroughTimeline(steps: [
        .milliseconds(400), .milliseconds(650), .milliseconds(900),
        .milliseconds(1900), .milliseconds(3000), .milliseconds(4100),
    ])
}
