import Foundation
import Testing

@testable import CrosstuneUI

/// One glyph per play action, drawn from one table.
struct TransportGlyphTests {
    @Test func repeatingOneTuneShowsItsOwnGlyph() {
        #expect(PlaylistControlText.repeatSymbol(.one) != PlaylistControlText.repeatSymbol(.list))
    }

    /// The play controls name no glyph themselves, so one edit to the table changes every screen.
    @Test(arguments: ["Player/PlaylistControls.swift", "Mac/PlayerDock.swift", "Player/FullPlayer.swift"])
    func playControlsReadTheirGlyphsFromTheTable(path: String) throws {
        let code = SourceScan.withoutComments(try SourceScan.text(at: SourceScan.url(of: path)))
        for name in ["\"shuffle\"", "\"repeat\"", "\"repeat.1\"", "\"backward.fill\"", "\"forward.fill\""] {
            #expect(code.contains(name) == false, "\(path) names \(name)")
        }
    }
}
