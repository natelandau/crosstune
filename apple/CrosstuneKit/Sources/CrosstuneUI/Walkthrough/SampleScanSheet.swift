import CrosstuneDesign
import SwiftUI

/// A drawn sheet of written music, the scan tile's picture on the walkthrough's tune card: the
/// followed tune's title over two staves of beamed eighth notes. Drawn rather than an image, so it
/// takes the palette in either appearance.
struct SampleScanSheet: View {
    /// The drawing's own coordinate space, scaled to fit whatever room the sheet has.
    private static let canvasSize = CGSize(width: 120, height: 64)
    /// The top line of each staff.
    private static let staffTops: [CGFloat] = [18, 44]
    private static let staffLineGap: CGFloat = 3.2
    /// Each note's height on its staff in half line gaps above the bottom line. Each staff starts
    /// at a different point in the list, so the two read as different bars.
    private static let pitches: [CGFloat] = [3, 5, 4, 2, 1, 3, 5, 6, 4, 3, 2, 4, 5, 3, 1, 2]
    private static let groupsPerStaff = 4
    private static let notesPerGroup = 4

    @Environment(\.spacing) private var spacing

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width / Self.canvasSize.width, size.height / Self.canvasSize.height)
            context.translateBy(
                x: (size.width - Self.canvasSize.width * scale) / 2,
                y: (size.height - Self.canvasSize.height * scale) / 2)
            context.scaleBy(x: scale, y: scale)
            context.draw(
                Text(WalkthroughSample.featured.name).font(.system(size: 7, design: .serif)),
                at: CGPoint(x: Self.canvasSize.width / 2, y: 5))
            let music = Self.music()
            context.stroke(music.staves, with: .color(Palette.textTertiary), lineWidth: 0.5)
            context.stroke(music.stems, with: .color(Palette.textPrimary), lineWidth: 0.7)
            context.stroke(music.beams, with: .color(Palette.textPrimary), lineWidth: 1.6)
            context.fill(music.heads, with: .color(Palette.textPrimary))
        }
        .padding(.vertical, spacing(6))
        .padding(.horizontal, spacing(8))
        .background {
            RoundedRectangle(cornerRadius: WalkthroughLayout.scanSheetCornerRadius)
                .fill(Palette.pageBackground)
                .stroke(Palette.border)
        }
        .rotationEffect(.degrees(WalkthroughLayout.scanSheetTilt))
    }

    private struct Music {
        var staves = Path()
        var stems = Path()
        var beams = Path()
        var heads = Path()
    }

    private static func music() -> Music {
        var music = Music()
        for (staff, top) in staffTops.enumerated() {
            for line in 0..<5 {
                let y = top + CGFloat(line) * staffLineGap
                music.staves.move(to: CGPoint(x: 2, y: y))
                music.staves.addLine(to: CGPoint(x: canvasSize.width - 2, y: y))
            }
            let bottomLine = top + 4 * staffLineGap
            for group in 0..<groupsPerStaff {
                var stemXs: [CGFloat] = []
                for note in 0..<notesPerGroup {
                    let x = 10 + CGFloat(group) * 27 + CGFloat(note) * 6
                    let pitch = pitches[(group * notesPerGroup + note + staff * 3) % pitches.count]
                    let y = bottomLine - pitch * staffLineGap / 2
                    music.heads.addEllipse(in: CGRect(x: x - 1.8, y: y - 1.4, width: 3.6, height: 2.8))
                    music.stems.move(to: CGPoint(x: x + 1.7, y: y))
                    music.stems.addLine(to: CGPoint(x: x + 1.7, y: top - 3))
                    stemXs.append(x + 1.7)
                }
                if let first = stemXs.first, let last = stemXs.last {
                    music.beams.move(to: CGPoint(x: first, y: top - 2.4))
                    music.beams.addLine(to: CGPoint(x: last, y: top - 2.4))
                }
            }
        }
        return music
    }
}
