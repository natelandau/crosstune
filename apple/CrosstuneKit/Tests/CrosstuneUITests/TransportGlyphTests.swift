import Foundation
import Testing

@testable import CrosstuneDesign
@testable import CrosstuneUI

/// One glyph per play action, drawn from one table.
struct TransportGlyphTests {
    /// Repeat off and repeat the list show the same glyph; only repeating one tune differs.
    @Test func theRepeatButtonShowsTheGlyphForItsMode() {
        let symbols = Transport.symbols
        #expect(PlaylistControlText.repeatSymbol(.off) == symbols.repeatList)
        #expect(PlaylistControlText.repeatSymbol(.list) == symbols.repeatList)
        #expect(PlaylistControlText.repeatSymbol(.one) == symbols.repeatOne)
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
