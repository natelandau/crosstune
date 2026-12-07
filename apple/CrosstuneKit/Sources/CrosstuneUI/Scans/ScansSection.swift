import CrosstuneDesign
import SwiftUI

/// A tune's scans on its page: the thumbnails' sizes, and how a thumbnail opens the viewer.
enum ScansSection {
    private static let compactThumbnailHeight: CGFloat = 120
    static let rowThumbnailHeight: CGFloat = 44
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

/// The Scans header's controls: Edit or Done once there is a scan to act on, then add.
struct ScanHeaderControls: View {
    let model: ScansModel
    @Binding var editing: Bool
    @Binding var adding: ScanAddChoice?

    @Environment(\.spacing) private var spacing

    var body: some View {
        let layout = model.layout
        HStack(spacing: spacing(4)) {
            if layout.showsEdit {
                #if os(macOS)
                    // The other headings' edit glyph, so a page has one edit idiom.
                    let name = editing ? ScanCopy.doneEditingScans : ScanCopy.editScans
                    let glyph = editing ? "checkmark" : EditGlyph.systemImage
                    Button(name, systemImage: glyph) { editing.toggle() }
                        .labelStyle(.iconOnly)
                        .help(name)
                #else
                    Button(editing ? ScanCopy.done : ScanCopy.edit) { editing.toggle() }
                        .accessibilityLabel(editing ? ScanCopy.doneEditingScans : ScanCopy.editScans)
                #endif
            }
            ScanAddMenu(isEnabled: layout.canAdd && !model.isAdding, choice: $adding)
                #if os(macOS)
                    .help(ScanCopy.addScans)
                #endif
        }
        .onChange(of: layout.showsEdit) { _, shows in
            if !shows { editing = false }
        }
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
    /// The split's columns report a compact width even on a wide iPad.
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

/// A row per scan to reorder and delete, in edit mode.
struct ScanEditRows: View {
    let model: ScansModel

    @Environment(\.spacing) private var spacing
    @State private var deleting: Scan?

    var body: some View {
        let scans = model.scans
        ForEach(scans.enumerated(), id: \.element.id) { index, scan in
            editRow(scan, index: index, count: scans.count)
        }
    }

    private func editRow(_ scan: Scan, index: Int, count: Int) -> some View {
        let status = ScanCopy.status(for: scan)
        return HStack(spacing: spacing(12)) {
            ScanThumbnail(scan: scan, index: index, height: ScansSection.rowThumbnailHeight)
                .scanThumbnailEdge(cornerRadius: 4)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: spacing.rowLineGap) {
                Text(ScanCopy.scan(index))
                if let status {
                    Text(status)
                        .font(.platform(.footnote))
                        .foregroundStyle(.textSecondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(role: .destructive) {
                deleting = scan
            } label: {
                Label(ScanCopy.deleteScan(index), systemImage: "trash")
                    .labelStyle(.iconOnly)
                    #if !os(macOS)
                        .foregroundStyle(Palette.danger)
                    #endif
                    .frame(minWidth: minimumTapTarget)
                    .tapTarget()
            }
            .iconButtonAppearance { $0.buttonStyle(.rowLine) }
            #if os(macOS)
                .help(ScanCopy.deleteScan(index))
            #endif
            if count > 1 {
                moveMenu(scan, index: index)
            }
        }
        .confirmsScanDelete($deleting.matching(scan.id)) { scan in
            Task { await model.delete(scan.id) }
        }
    }

    /// Moves the scan to another place in the order, the one way to reorder scans.
    private func moveMenu(_ scan: Scan, index: Int) -> some View {
        Menu {
            Section(ScanCopy.moveScan(index)) {
                ForEach(model.places(for: scan), id: \.self) { place in
                    Button(place.label, systemImage: place.systemImage) { model.move(scan, to: place) }
                }
            }
        } label: {
            Label(ScanCopy.reorderScan(index), systemImage: "arrow.up.arrow.down")
                .labelStyle(.iconOnly)
                #if !os(macOS)
                    .foregroundStyle(.tint)
                #endif
                .frame(minWidth: minimumTapTarget)
                .tapTarget()
        }
        .menuIndicator(.hidden)
        .iconButtonAppearance { $0.rowLineMenuAppearance() }
        #if os(macOS)
            .help(ScanCopy.reorderScan(index))
        #endif
    }
}

/// A thumbnail's rounded corners. On the Mac a hairline holds a white page's edge on the white
/// page behind it, every thumbnail shares one radius, and dark mode dims the scan a little so
/// it does not glare.
private struct ScanThumbnailEdge: ViewModifier {
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        #if os(macOS)
            let shape = RoundedRectangle(cornerRadius: ScansSection.macCornerRadius)
            content
                .overlay { Palette.imageDim }
                .clipShape(shape)
                .overlay { shape.strokeBorder(Palette.border, lineWidth: 1) }
        #else
            content.clipShape(.rect(cornerRadius: cornerRadius))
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
