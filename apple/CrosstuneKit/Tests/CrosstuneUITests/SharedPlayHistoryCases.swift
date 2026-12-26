import CrosstuneTestSupport
import Foundation
import Testing

@testable import CrosstuneUI

private struct Input: Decodable, Sendable {
    struct Play: Decodable, Sendable {
        let kind: String
        let timed: Bool
        let listenedMs: Int64
        let lengthMs: Int64?
        let end: String
        let restartsPrevious: Bool
        let openedExternally: Bool
        let service: String?
    }

    let play: Play
}

private struct Expected: Decodable, Sendable {
    let written: Bool
    let listenedMs: Int64?
    let timed: Bool?
    let skipped: Bool?
    let repeated: Bool?
    let openedExternally: Bool?
    let service: String?
}

/// Reads fixtures/play-history, which the web client also reads.
@Suite struct SharedPlayHistoryCases {
    fileprivate static let cases: [SharedCase<Input, Expected>] = SharedCases.loadOrTrap(
        "play-history", platform: .apple, minimum: 14)

    @Test(arguments: cases)
    fileprivate func decidesLikeTheSharedCase(sharedCase: SharedCase<Input, Expected>) throws {
        let play = sharedCase.input.play
        let kind: PlayerItem.Kind = try #require(["recording": .recording, "link": .link][play.kind])
        let end = try #require(PlayEnd(rawValue: play.end))
        let row = PlayLog.decideRow(
            EndedPlay(
                kind: kind, timed: play.timed, listenedMs: play.listenedMs, lengthMs: play.lengthMs, end: end,
                restartsPrevious: play.restartsPrevious, openedExternally: play.openedExternally,
                service: play.service))

        let expected = sharedCase.expected
        guard expected.written else {
            #expect(row == nil)
            return
        }
        #expect(
            row
                == PlayRowFields(
                    listenedMs: try #require(expected.listenedMs), timed: try #require(expected.timed as Bool?),
                    skipped: try #require(expected.skipped as Bool?),
                    repeated: try #require(expected.repeated as Bool?),
                    openedExternally: try #require(expected.openedExternally as Bool?), service: expected.service))
    }
}
