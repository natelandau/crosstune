import CrosstuneAnalytics
import CrosstuneDesign
import CrosstuneStore
import Foundation
import GRDB
import ImageIO
import Observation
import SwiftUI
import UniformTypeIdentifiers
import os

/// Which scan the pager shows and what its indicator says.
enum ScanPager {
    /// The scan the viewer opens on: the one asked for, or the last when scans have gone since.
    static func initialScan(ids: [String], startIndex: Int) -> String? {
        guard !ids.isEmpty else { return nil }
        return ids[min(max(0, startIndex), ids.count - 1)]
    }

    /// The scan to show once the scans change: the same scan wherever it moved, else the one
    /// that took its place, else the one before it when the last went, or nil when none is left.
    static func shownAfterChange(_ shown: String?, from old: [String], to new: [String]) -> String? {
        guard let shown, !new.contains(shown) else { return shown }
        guard !new.isEmpty else { return nil }
        return new[min(old.firstIndex(of: shown) ?? 0, new.count - 1)]
    }

    /// "2 of 3" for the scan on show, counting a scan that has left the tune as the first.
    static func indicator(shown: String?, ids: [String]) -> String {
        guard !ids.isEmpty else { return "" }
        let index = shown.flatMap { ids.firstIndex(of: $0) } ?? 0
        return ScanCopy.scanCount(index: index, total: ids.count)
    }
}

/// How far a scan zooms: fitted to the screen, twice that on a double tap, and up to the
/// maximum with a pinch.
enum ScanZoom {
    static let fit: CGFloat = 1
    static let double: CGFloat = 2
    static let maximum: CGFloat = 5

    static func toggled(_ scale: CGFloat) -> CGFloat {
        scale > fit ? fit : double
    }

    static func clamped(_ scale: CGFloat) -> CGFloat {
        min(max(scale, fit), maximum)
    }

    /// A pan held to how far the zoomed scan overflows its container, so an edge of the scan
    /// never pulls in past the container's edge. A scan fitted inside `container` keeps its
    /// aspect ratio, so it may overflow on one axis only.
    static func clampedOffset(
        _ offset: CGSize, container: CGSize, aspectRatio: CGFloat, scale: CGFloat
    ) -> CGSize {
        guard container.width > 0, container.height > 0, aspectRatio > 0 else { return .zero }
        let fitted =
            container.width / container.height > aspectRatio
            ? CGSize(width: container.height * aspectRatio, height: container.height)
            : CGSize(width: container.width, height: container.width / aspectRatio)
        let reach = CGSize(
            width: max(0, (fitted.width * scale - container.width) / 2),
            height: max(0, (fitted.height * scale - container.height) / 2))
        return CGSize(
            width: min(max(offset.width, -reach.width), reach.width),
            height: min(max(offset.height, -reach.height), reach.height))
    }
}

/// An item in the viewer's More menu, which acts on the scan on show.
enum ScanViewerAction: CaseIterable {
    case moveEarlier
    case moveLater
    case share
    case delete

    static let moveEarlierTitle = "Move Earlier"
    static let moveLaterTitle = "Move Later"

    var label: String {
        switch self {
        case .moveEarlier: Self.moveEarlierTitle
        case .moveLater: Self.moveLaterTitle
        case .share: RecordingExportText.share
        case .delete: ScanCopy.delete
        }
    }

    var systemImage: String {
        switch self {
        case .moveEarlier: "arrow.left"
        case .moveLater: "arrow.right"
        case .share: "square.and.arrow.up"
        case .delete: "trash"
        }
    }

    /// What choosing the item does to the scan on show.
    enum Response: Equatable {
        /// Moves it one place along, at once.
        case move(MovePlace)
        case share
        /// Asks first; only the question's own Delete removes the scan.
        case askToDelete
    }

    var response: Response {
        switch self {
        case .moveEarlier: .move(.up)
        case .moveLater: .move(.down)
        case .share: .share
        case .delete: .askToDelete
        }
    }

    /// Whether the item acts on the scan at `index` of `count`: a move only where there is a
    /// place to go, and Share only once the scan's image is on this device.
    func isEnabled(index: Int, count: Int, hasFile: Bool) -> Bool {
        switch self {
        case .moveEarlier: index > 0
        case .moveLater: index < count - 1
        case .share: hasFile
        case .delete: true
        }
    }
}

/// The viewer's live read of a tune: its title and scans, or gone. The scans, their moves, and
/// their deletes are the Scans section's own, so a move shows at once here as it does there.
@MainActor
@Observable
final class ScanViewerModel {
    enum Phase: Equatable {
        case loading
        case shown(title: String, scans: [Scan])
        /// The tune is gone, or has no scan left to show.
        case gone
    }

    /// The tune's title once read, or that the tune is gone.
    private enum TuneRead: Equatable {
        case loading
        case titled(String)
        case gone
    }

    let scans: ScansModel
    private let store: CrosstuneStore
    private let tune: LiveQuery<TuneRead>
    private static let logger = Logger(subsystem: "app.crosstune.Crosstune", category: "scan-viewer")

    init(store: CrosstuneStore, tuneID: String, analytics: AnalyticsClient = .noop) {
        self.store = store
        scans = ScansModel(store: store, tuneID: tuneID, analytics: analytics)
        tune = LiveQuery(store, initial: .loading) { db in
            guard let tune = try Tune.fetchOne(db, key: tuneID), tune.deletedAt == nil else { return .gone }
            return .titled(tune.title)
        }
    }

    var phase: Phase {
        switch tune.value {
        case .loading: return .loading
        case .gone: return .gone
        case .titled(let title):
            guard scans.isLoaded else { return .loading }
            let shown = scans.scans
            return shown.isEmpty ? .gone : .shown(title: title, scans: shown)
        }
    }

    var folder: URL { store.scansFolder }
    /// Why the last move or delete failed, until the next one.
    var failure: String? { scans.failure }

    func delete(_ scanID: String) async {
        await scans.delete(scanID)
    }

    /// Moves the scan one place earlier or later, as the More menu's `action` says.
    func move(_ scanID: String, _ action: ScanViewerAction) {
        guard case .move(let place) = action.response, let scan = scans.scans.first(where: { $0.id == scanID }) else {
            return
        }
        scans.move(scan, to: place)
    }

    /// Notes a scan whose file will not decode, once per scan while the viewer is open.
    @ObservationIgnored private var reported: Set<String> = []

    func reportBroken(_ scanID: String) {
        guard reported.insert(scanID).inserted else { return }
        Self.logger.error("A scan image could not be decoded: \(scanID, privacy: .public)")
    }
}

/// A tune's scans over the whole shell, one at a time, for reading at a jam: swipe between them,
/// pinch or double-tap to zoom, Invert for light marks on a dark page. The screen stays awake while
/// it is up. Full screen on iPhone and iPad; a window-filling sheet on Mac, closed by Escape.
public struct ScanViewer: View {
    public static let invertStorageKey = "crosstune.scanInvert"

    #if os(macOS)
        static let macSize = MacSheetSize(minWidth: 640, idealWidth: 820, minHeight: 640, idealHeight: 900)

        /// The scan background the page lies on: the field gray in light, so a white page contrasts
        /// with it, and the surface in dark, where the page is lighter than the background.
        static func scanBackgroundHex(_ scheme: ColorScheme) -> String {
            Palette.hex(scheme == .dark ? .surface : .field, scheme)
        }

        static var scanBackground: Color {
            Palette.dynamic(
                light: KeyColor.RGB(hex: scanBackgroundHex(.light)), dark: KeyColor.RGB(hex: scanBackgroundHex(.dark)))
        }
    #endif

    private let tuneID: String
    private let startIndex: Int
    private let onShow: (Int) -> Void

    @Environment(\.store) private var store
    @Environment(\.analytics) private var analytics
    @State private var model: ScanViewerModel?

    /// `onShow` hears the position of each scan the viewer turns to, the first included.
    public init(tuneID: String, startIndex: Int, onShow: @escaping (Int) -> Void = { _ in }) {
        self.tuneID = tuneID
        self.startIndex = startIndex
        self.onShow = onShow
    }

    public var body: some View {
        Group {
            if let model {
                ScanViewerContent(model: model, startIndex: startIndex, onShow: onShow)
            } else {
                Color.clear
            }
        }
        .task(id: tuneID) {
            guard let store else { return }
            model = ScanViewerModel(store: store, tuneID: tuneID, analytics: analytics)
        }
        .shellSheet()
    }
}

private struct ScanViewerContent: View {
    let model: ScanViewerModel
    let startIndex: Int
    let onShow: (Int) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        switch model.phase {
        case .loading:
            Color.clear
        case .gone:
            // A tune deleted, or emptied of scans, while open has nothing left to show.
            Color.clear.onAppear { dismiss() }
        case .shown(let title, let scans):
            ScanViewerBody(model: model, title: title, scans: scans, startIndex: startIndex, onShow: onShow)
        }
    }
}

/// The pager and its toolbar, once the tune's scans are in hand.
private struct ScanViewerBody: View {
    let model: ScanViewerModel
    let title: String
    let scans: [Scan]
    let onShow: (Int) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(ScanViewer.invertStorageKey) private var invert = false
    @State private var shown: String?
    @State private var scale = ScanZoom.fit
    /// The side safe areas the pager runs under, given back to each page as padding.
    @State private var sideInsets = EdgeInsets()
    /// The scan the More menu's Delete asks about.
    @State private var deleting: Scan?

    private func turn(by step: Int, ids: [String]) {
        let index = (shown.flatMap { ids.firstIndex(of: $0) } ?? 0) + step
        guard ids.indices.contains(index) else { return }
        withAnimation(Motion.stateChange(phone: .snappy, reduceMotion: reduceMotion)) { shown = ids[index] }
    }

    init(model: ScanViewerModel, title: String, scans: [Scan], startIndex: Int, onShow: @escaping (Int) -> Void) {
        self.model = model
        self.title = title
        self.scans = scans
        self.onShow = onShow
        _shown = State(initialValue: ScanPager.initialScan(ids: scans.map(\.id), startIndex: startIndex))
    }

    private var ids: [String] { scans.map(\.id) }
    private var shownIndex: Int { shown.flatMap { ids.firstIndex(of: $0) } ?? 0 }

    private var zoomed: Binding<Bool> {
        Binding {
            scale > ScanZoom.fit
        } set: { zoomed in
            withAnimation(Motion.stateChange(phone: .snappy, reduceMotion: reduceMotion)) {
                scale = zoomed ? ScanZoom.double : ScanZoom.fit
            }
        }
    }

    /// The scans side by side, one to a page, turned by a swipe, the arrows, or the edge buttons.
    private var pager: some View {
        let shownIndex = shownIndex
        return ScrollViewReader { proxy in
            pages(shownIndex: shownIndex, proxy: proxy)
        }
    }

    private func pages(shownIndex: Int, proxy: ScrollViewProxy) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(scans.enumerated(), id: \.element.id) { index, scan in
                    ScanSlide(
                        scan: scan, index: index, folder: model.folder, invert: invert,
                        // Only the scans beside the one shown hold their image, so twenty
                        // full scans never sit decoded in memory at once.
                        isNear: abs(index - shownIndex) <= 1,
                        scale: scan.id == shown ? $scale : .constant(ScanZoom.fit),
                        onBroken: { model.reportBroken(scan.id) },
                        onDelete: { Task { await model.delete(scan.id) } }
                    )
                    #if os(macOS)
                        // The page sits on the scan background with room for its shadow and the edge buttons.
                        .elevation(.float)
                        .padding(.horizontal, 56)
                        .padding(.vertical, 20)
                    #else
                        .padding(.leading, sideInsets.leading)
                        .padding(.trailing, sideInsets.trailing)
                    #endif
                    .containerRelativeFrame([.horizontal, .vertical])
                    .id(scan.id)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        #if os(iOS)
            // Paging turns by the whole width, so a page narrowed by a side safe area, such as the
            // closed iPhone Duo's vertical bar or a landscape iPhone's camera, would leave the next
            // page showing at its edge.
            .ignoresSafeArea(.container, edges: .horizontal)
            .onGeometryChange(for: EdgeInsets.self) {
                $0.safeAreaInsets
            } action: {
                sideInsets = $0
            }
        #endif
        .scrollPosition(id: $shown)
        .scrollIndicators(.never)
        // A zoomed scan pans under the finger rather than turning to the next.
        .scrollDisabled(scale > ScanZoom.fit)
        .onChange(of: shown) { scale = ScanZoom.fit }
        .onChange(of: ids) { old, new in
            let next = ScanPager.shownAfterChange(shown, from: old, to: new)
            if next != shown {
                shown = next
            } else if let next, old.firstIndex(of: next) != new.firstIndex(of: next) {
                // A moved scan stays on screen in its new place, where the pager's offset alone
                // would show the scan that took its old one.
                proxy.scrollTo(next)
            }
        }
        .onChange(of: shownIndex, initial: true) { onShow(shownIndex) }
        .onChange(of: model.scans.announcement) { _, announcement in
            if let announcement { AccessibilityNotification.Announcement(announcement.text).post() }
        }
    }

    /// The scan on show, which the More menu acts on.
    private var shownScan: Scan? { scans.first { $0.id == shown } }

    /// Move Earlier, Move Later, and Share, then Delete in its own group, each acting on the scan
    /// on show. Delete asks first, from the menu, so the question points there.
    private var moreMenu: some View {
        let scan = shownScan
        let index = shownIndex
        return Menu {
            ForEach(ScanViewerAction.allCases, id: \.self) { action in
                let isEnabled =
                    scan != nil
                    && action.isEnabled(index: index, count: ids.count, hasFile: scan?.file != nil)
                if action == .delete { Divider() }
                menuItem(action, scan: scan, index: index)
                    .disabled(!isEnabled)
            }
        } label: {
            Label(TuneScreen.moreActions, systemImage: "ellipsis")
                .labelStyle(.iconOnly)
        }
        #if os(macOS)
            .iconButtonMenuAppearance()
            .help(TuneScreen.moreActions)
        #endif
        .confirmsScanDelete($deleting) { scan in
            Task { await model.delete(scan.id) }
        }
    }

    @ViewBuilder private func menuItem(_ action: ScanViewerAction, scan: Scan?, index: Int) -> some View {
        if action == .share, let scan, let file = scan.file {
            let name = ScanCopy.scan(index)
            ShareLink(
                item: SharedScan(url: model.folder.appending(path: file.fileName), name: name),
                preview: SharePreview(name)
            ) {
                Label(action.label, systemImage: action.systemImage)
            }
        } else {
            Button(role: action == .delete ? .destructive : nil) {
                guard let scan else { return }
                switch action.response {
                case .move: model.move(scan.id, action)
                case .askToDelete: deleting = scan
                case .share: break
                }
            } label: {
                Label(action.label, systemImage: action.systemImage)
            }
        }
    }

    private var failureBar: some View {
        Group {
            if let failure = model.failure {
                FailureText(failure)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                    #if os(iOS)
                        .background(.bar)
                    #endif
            }
        }
    }

    var body: some View {
        content
            .modifier(KeepsScreenAwake())
    }

    #if os(macOS)
        /// A neutral scan background in both appearances, the tune's title over the count, and the controls
        /// on the title's line, with Close last and Escape closing.
        private var content: some View {
            MacSheet(
                reading: title, subtitle: ScanPager.indicator(shown: shown, ids: ids),
                size: ScanViewer.macSize, escape: close
            ) {
                Group {
                    toggle(ScanCopy.zoom, systemImage: "plus.magnifyingglass", isOn: zoomed)
                    toggle(ScanCopy.invert, systemImage: "circle.lefthalf.filled", isOn: $invert)
                }
                moreMenu
                Button(SheetCloseButton.close, action: close)
                    .buttonStyle(.macSecondary)
                    .padding(.leading, 4)
            } content: {
                pager
                    .background(ScanViewer.scanBackground)
                    .overlay(alignment: .leading) {
                        edgeButton(ScanCopy.previousScan, systemImage: "chevron.left", key: .leftArrow, step: -1)
                            .disabled(shownIndex == 0)
                    }
                    .overlay(alignment: .trailing) {
                        edgeButton(ScanCopy.nextScan, systemImage: "chevron.right", key: .rightArrow, step: 1)
                            .disabled(shownIndex >= ids.count - 1)
                    }
                    .safeAreaInset(edge: .top, spacing: 0) { failureBar }
                    .overlay(alignment: .top) {
                        Rectangle().fill(Palette.border).frame(height: 1)
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("\(title) \(ScanCopy.scans.lowercased())")
                    .macSurfaceContainer()
            }
        }

        private func close() {
            dismiss()
        }

        /// An icon button that toggles `isOn`.
        private func toggle(_ title: String, systemImage: String, isOn: Binding<Bool>) -> some View {
            Button {
                isOn.wrappedValue.toggle()
            } label: {
                Image(systemName: systemImage)
            }
            .buttonStyle(.icon(isOn: isOn.wrappedValue))
            .help(title)
            .accessibilityLabel(title)
        }

        /// A mouse has no swipe, so the Mac turns scans with these and the arrow keys.
        private func edgeButton(_ title: String, systemImage: String, key: KeyEquivalent, step: Int) -> some View {
            Button(title, systemImage: systemImage) { turn(by: step, ids: ids) }
                .labelStyle(.iconOnly)
                .buttonStyle(.icon)
                .background(Palette.surfaceRaised, in: .circle)
                .keyboardShortcut(key, modifiers: [])
                .help(title)
                .padding(.horizontal, 12)
        }
    #else
        private var content: some View {
            NavigationStack {
                pager
                    .background(invert ? Color.black : Color.white)
                    .safeAreaInset(edge: .top, spacing: 0) { failureBar }
                    .navigationTitle(ScanPager.indicator(shown: shown, ids: ids))
                    .navigationBarTitleDisplayMode(.inline)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("\(title) \(ScanCopy.scans.lowercased())")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            SheetCloseButton { dismiss() }
                        }
                        ToolbarItemGroup(placement: .primaryAction) {
                            Toggle(isOn: zoomed) {
                                Label(ScanCopy.zoom, systemImage: "plus.magnifyingglass")
                            }
                            Toggle(isOn: $invert) {
                                Label(ScanCopy.invert, systemImage: "circle.lefthalf.filled")
                            }
                            moreMenu
                        }
                    }
            }
        }
    #endif
}

/// A scan's image shared as a file named for its place, such as "Scan 2.jpg", rather than by
/// the name it is stored under.
private struct SharedScan: Transferable {
    let url: URL
    let name: String

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .jpeg) { SentTransferredFile($0.url) }
            .suggestedFileName { "\($0.name).jpg" }
    }
}

/// One scan at full size: fitted to its container, zoomed by a pinch or a double tap, and panned
/// while zoomed. A scan whose file has not arrived shows its placeholder; one that will not
/// decode says so, and offers Delete where there is `onDelete`, which runs once the person
/// confirms.
struct ScanSlide: View {
    let scan: Scan
    let index: Int
    let folder: URL
    let invert: Bool
    let isNear: Bool
    @Binding var scale: CGFloat
    let onBroken: () -> Void
    let onDelete: (() -> Void)?
    /// A single tap, where there is one. It waits out a double tap, which zooms.
    var onTap: (() -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var decoded: (key: String, image: CGImage?)?
    @State private var pinchStart: CGFloat?
    @State private var offset: CGSize = .zero
    @State private var deleting: Scan?
    @State private var dragStart: CGSize?
    @State private var size: CGSize = .zero

    var body: some View {
        let key = scan.file.map { ScanThumbnail.key(scan: scan.record, file: $0) }
        let image = decoded?.key == key ? decoded?.image : nil
        Group {
            if scan.file == nil {
                placeholder.modifier(SlideTap(onTap: onTap))
            } else if let image, isNear {
                scanImage(image)
            } else if key != nil && decoded?.key == key && image == nil {
                broken.modifier(SlideTap(onTap: onTap))
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // The whole slide, so a zoomed or panned scan stays covered.
        .contentMask()
        .task(id: isNear ? key : nil) {
            guard isNear, let key, let file = scan.file, decoded?.key != key else { return }
            let url = folder.appending(path: file.fileName)
            let image = await Task.detached(priority: .userInitiated) { ScanThumbnail.decodeFull(url) }.value
            // A scan that moved out of reach mid-decode keeps neither the pixels nor a report.
            guard !Task.isCancelled else { return }
            if image == nil { onBroken() }
            decoded = (key, image)
        }
        .onChange(of: isNear) { _, near in
            // A scan out of reach lets go of its pixels.
            if !near { decoded = nil }
        }
        .onGeometryChange(for: CGSize.self) {
            $0.size
        } action: {
            size = $0
            // A turn or resize changes how far the zoomed scan overflows, so the pan follows it.
            offset = ScanZoom.clampedOffset(offset, container: $0, aspectRatio: scan.aspectRatio, scale: scale)
        }
        .onChange(of: scale) { _, new in
            offset = ScanZoom.clampedOffset(offset, container: size, aspectRatio: scan.aspectRatio, scale: new)
        }
    }

    private func scanImage(_ image: CGImage) -> some View {
        Image(decorative: image, scale: 1)
            .resizable()
            .aspectRatio(contentMode: .fit)
            .modifier(Inverted(isOn: invert))
            .scaleEffect(scale)
            .offset(offset)
            .accessibilityLabel(ScanCopy.scan(index))
            .accessibilityAddTraits(.isImage)
            .contentShape(.rect)
            .onTapGesture(count: 2) {
                withAnimation(Motion.stateChange(phone: .snappy, reduceMotion: reduceMotion)) {
                    scale = ScanZoom.toggled(scale)
                }
            }
            // After the double tap, so a single tap waits until it is not the first of two.
            .modifier(SlideTap(onTap: onTap))
            .gesture(
                MagnifyGesture()
                    .onChanged { value in
                        let start = pinchStart ?? scale
                        pinchStart = start
                        scale = ScanZoom.clamped(start * value.magnification)
                    }
                    .onEnded { _ in pinchStart = nil }
            )
            .simultaneousGesture(
                DragGesture()
                    .onChanged { value in
                        guard scale > ScanZoom.fit else { return }
                        let start = dragStart ?? offset
                        dragStart = start
                        offset = ScanZoom.clampedOffset(
                            CGSize(
                                width: start.width + value.translation.width,
                                height: start.height + value.translation.height),
                            container: size, aspectRatio: scan.aspectRatio, scale: scale)
                    }
                    .onEnded { _ in dragStart = nil },
                isEnabled: scale > ScanZoom.fit
            )
    }

    private var placeholder: some View {
        Rectangle()
            .fill(Palette.border)
            .aspectRatio(scan.aspectRatio, contentMode: .fit)
            .frame(maxWidth: 640)
            .overlay {
                if scan.record.state == ScanRecord.pendingUpload {
                    Text(ScanCopy.waiting)
                        .font(.platform(.footnote))
                        .foregroundStyle(.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding()
                } else {
                    ProgressView()
                        .accessibilityLabel(ScanCopy.downloadingScan(index))
                }
            }
            .padding()
    }

    private var broken: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.platform(.largeTitle, mac: .columnTitle))
                .foregroundStyle(.textSecondary)
                .accessibilityHidden(true)
            Text(ScanCopy.unreadableScan)
                .font(.platform(.headline))
                .foregroundStyle(invert ? Color.white : Palette.textPrimary)
            if let onDelete {
                Button(ScanCopy.delete, role: .destructive) { deleting = scan }
                    .buttonStyle(.tinted)
                    .accessibilityLabel(ScanCopy.deleteScan(index))
                    .confirmsScanDelete($deleting) { _ in onDelete() }
            }
        }
        .padding(32)
    }
}

/// A scan slide's single tap, where it has one.
private struct SlideTap: ViewModifier {
    let onTap: (() -> Void)?

    func body(content: Content) -> some View {
        if let onTap {
            content.onTapGesture(perform: onTap)
        } else {
            content
        }
    }
}

/// Light marks on a dark page, when on.
private struct Inverted: ViewModifier {
    let isOn: Bool

    func body(content: Content) -> some View {
        if isOn {
            content.colorInvert()
        } else {
            content
        }
    }
}

/// A tune whose scans to show, as the viewer's presentation identity, and where it was asked for.
struct ScanRequest: Identifiable, Equatable {
    let tuneID: String
    let startIndex: Int
    let origin: ScanViewOrigin

    var id: String { tuneID }
}

/// The scan viewer the tune screen and tune rows ask for, presented over the whole shell, and
/// the read of which tunes have scans that every row's Scans action follows.
/// Each look at the scans is logged into the shell's store, timed while this window is in the
/// foreground, so each window counts its own viewer.
struct ScanScreens: ViewModifier {
    @State private var request: ScanRequest?
    /// The position of the scan the open viewer shows, which its close zooms back into.
    @State private var shownIndex: Int?
    @State private var tunes: ScanTunes?
    /// Made once the store is known, for that store; nil while there is none.
    @State private var log: ScanViewLog?
    @State private var source = UUID()
    @Environment(\.analytics) private var analytics
    @Environment(\.tuneScreenActions) private var tuneScreenActions
    @Environment(\.store) private var store
    @Environment(\.scenePhase) private var scenePhase
    #if os(iOS)
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Namespace private var zoom
    #endif

    /// The zoom source a tune page's thumbnail marks, so the viewer opened on that scan zooms
    /// out of it and back into it.
    static func sourceID(tuneID: String, index: Int) -> String {
        "\(tuneID)#\(index)"
    }

    /// The thumbnail the viewer for `request` zooms out of and back into: the scan showing
    /// now, once the viewer has said, else the one it opened on. Only the tune page marks its
    /// thumbnails; a row's Scans action has none.
    static func zoomSourceID(_ request: ScanRequest, shownIndex: Int?) -> String? {
        guard request.origin == .tune else { return nil }
        return sourceID(tuneID: request.tuneID, index: shownIndex ?? request.startIndex)
    }

    func body(content: Content) -> some View {
        content
            .environment(\.tuneScreenActions, withViewScans)
            #if os(iOS)
                .environment(\.scanZoom, zoomNamespace)
            #endif
            .environment(tunes)
            .task(id: store.map(ObjectIdentifier.init)) {
                tunes = store.map(ScanTunes.init(store:))
                // Another account's store gets a log of its own, dropping the view open in this one.
                log = store.map {
                    ScanViewLog(
                        writer: .store($0), analytics: analytics, isForeground: scenePhase != .background)
                }
            }
            .onChange(of: request) { old, new in
                log?.follow(from: old, to: new)
                shownIndex = nil
            }
            .onChange(of: scenePhase) {
                log?.foreground(scenePhase != .background)
            }
            #if os(macOS)
                .sheet(item: $request) { request in
                    ScanViewer(tuneID: request.tuneID, startIndex: request.startIndex)
                    .macSheetFrame(ScanViewer.macSize)
                    .onDisappear { log?.viewerDisappeared(tuneID: request.tuneID) }
                }
            #else
                .fullScreenCover(item: $request) { request in
                    ScanViewer(tuneID: request.tuneID, startIndex: request.startIndex) { shownIndex = $0 }
                    .onDisappear { log?.viewerDisappeared(tuneID: request.tuneID) }
                    .zooms(from: Self.zoomSourceID(request, shownIndex: shownIndex), in: zoomNamespace)
                }
            #endif
    }

    #if os(iOS)
        private var zoomNamespace: Namespace.ID? {
            reduceMotion ? nil : zoom
        }
    #endif

    /// The tune screen's actions as set further out, with the viewer opening on a scan.
    private var withViewScans: TuneScreenActions {
        tuneScreenActions.supplied(by: source) { actions in
            actions.viewScans = { tuneID, startIndex, origin in
                request = ScanRequest(tuneID: tuneID, startIndex: startIndex, origin: origin)
            }
        }
    }
}
