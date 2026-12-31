import CrosstuneDesign
import SwiftUI

/// A tune's scans on its page: the thumbnails' sizes, and how a thumbnail opens the viewer.
enum ScansSection {
    private static let compactThumbnailHeight: CGFloat = 120
    #if os(macOS)
        static let macCornerRadius: CGFloat = 6
    #endif

    /// The page's thumbnail height: taller at regular width on iOS, where the page has room.
    static func thumbnailHeight(regular: Bool) -> CGFloat {
        #if os(iOS)
            regular ? PadStyle.scanThumbnailHeight : compactThumbnailHeight
        #else
            compactThumbnailHeight
        #endif
    }

    /// Opens the viewer on the scan at `index`, logged as opened from the tune screen.
    @MainActor
    static func open(tuneID: String, index: Int, actions: TuneScreenActions) {
        actions.viewScans?(tuneID, index, .tune)
    }
}

/// The Scans header's control: a "+" that opens the add menu.
struct ScanHeaderControls: View {
    let model: ScansModel
    @Binding var adding: ScanAddChoice?

    var body: some View {
        ScanAddMenu(isEnabled: model.layout.canAdd && !model.isAdding, choice: $adding)
            #if os(macOS)
                .help(ScanCopy.addScans)
            #endif
    }
}

/// The scans as thumbnails in lines that wrap, each opening the viewer, so the page scrolls only
/// up and down.
struct ScanStrip: View {
    let model: ScansModel
    let tuneID: String

    @Environment(\.tuneScreenActions) private var actions
    @Environment(\.scanZoom) private var scanZoom
    @Environment(\.spacing) private var spacing
    /// Decides the thumbnails' height. The size class cannot: it is regular in every split column
    /// and also on screens outside the split.
    @Environment(\.inPadSplit) private var inPadSplit

    var body: some View {
        let height = tileHeight
        FlowLayout(spacing: spacing(12), lineSpacing: spacing(12)) {
            ForEach(model.scans.enumerated(), id: \.element.id) { index, scan in
                tile(scan, index: index, height: height)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(ScanCopy.scans)
    }

    private var tileHeight: CGFloat {
        #if os(iOS)
            ScansSection.thumbnailHeight(regular: inPadSplit)
        #else
            ScansSection.thumbnailHeight(regular: false)
        #endif
    }

    private func tile(_ scan: Scan, index: Int, height: CGFloat) -> some View {
        let status = ScanCopy.status(for: scan)
        let width = height * scan.aspectRatio
        return VStack(alignment: .leading, spacing: spacing(4)) {
            Button {
                ScansSection.open(tuneID: tuneID, index: index, actions: actions)
            } label: {
                ScanThumbnail(scan: scan, index: index, height: height)
                    .scanThumbnailEdge(cornerRadius: 6)
                    .contentShape(.rect)
            }
            .buttonStyle(.labelOnly)
            .zoomSource(id: ScanScreens.sourceID(tuneID: tuneID, index: index), in: scanZoom)
            .disabled(actions.viewScans == nil)
            .accessibilityLabel(ScanCopy.openScan(index))
            .accessibilityHint(status ?? "", isEnabled: status != nil)
            if let status {
                Text(status)
                    .font(.platform(.caption))
                    .foregroundStyle(.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityHidden(true)
            }
        }
        // A note under a narrow scan widens its column rather than wrapping one word to a line.
        .frame(width: status == nil ? width : max(width, 128), alignment: .leading)
    }
}

/// A thumbnail's rounded corners and thin outline, which holds a white page's edge on the white
/// page behind it. On the Mac every thumbnail shares one radius, and dark mode dims the scan a
/// little so it does not glare.
private struct ScanThumbnailEdge: ViewModifier {
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        #if os(macOS)
            let shape = RoundedRectangle(cornerRadius: ScansSection.macCornerRadius)
            content
                .overlay { Palette.imageDim }
                .clipShape(shape)
                .overlay { shape.strokeBorder(Palette.borderStrong, lineWidth: 1) }
        #else
            let shape = RoundedRectangle(cornerRadius: cornerRadius)
            content
                .clipShape(shape)
                .overlay { shape.strokeBorder(Palette.borderStrong, lineWidth: 1) }
        #endif
    }
}

extension View {
    /// Rounds a scan thumbnail, `cornerRadius` off the Mac.
    fileprivate func scanThumbnailEdge(cornerRadius: CGFloat) -> some View {
        modifier(ScanThumbnailEdge(cornerRadius: cornerRadius))
    }

    /// Asks before deleting the scan `deleting` holds, then runs `delete`. Put it on the row or
    /// button that asked, with `deleting` narrowed to it, so the question points there.
    func confirmsScanDelete(_ deleting: Binding<Scan?>, delete: @escaping (Scan) -> Void) -> some View {
        self
            .coversShell(deleting.wrappedValue != nil)
            .confirmationDialog(ScanCopy.deleteTitle, item: deleting, titleVisibility: .visible) { scan in
                Button(ScanCopy.delete, role: .destructive) { delete(scan) }
            } message: { scan in
                Text(ScanCopy.deleteMessage(scan))
            }
    }
}
