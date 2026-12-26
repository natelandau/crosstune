import CrosstuneDesign
import CrosstuneRecording
import CrosstuneStore
import SwiftUI

/// Words for the button that moves the map to where the musician is.
enum PositionText {
    static let noteTitle = "Show where you are"
    static let noteBody =
        "Crosstune uses your location to move the map to you, and to save where you make each recording."
    static let off = "Location access is off."

    // MARK: VoiceOver

    /// Also the button's tooltip on the Mac.
    static let button = "Show My Location"
}

/// What the map says about the musician's position in place of showing it.
enum PositionNote {
    /// Why Crosstune wants the position, before the system asks for access.
    case ask
    case off
    /// Access is allowed, and the system gave no position.
    case notFound
}

/// What a search for the musician's position uses, and the map it moves.
struct PositionContext {
    let access: LocationAccess
    let device: any LocationProvider
    let map: RecordingsMapModel
}

/// Finds where the musician is for the map, and holds what the map says when it cannot. The
/// position goes to the map model alone, and is never stored, logged, or sent.
@MainActor @Observable
final class PositionFinder {
    private(set) var note: PositionNote?
    /// The search for the position under way or last ended, whose phase the button shows. Nil once
    /// stopped, so a stopped search that has not ended never holds up the next.
    private(set) var search: WorkRunner?
    @ObservationIgnored private var work: Task<Void, Never>?

    private var isSearching: Bool { search.map { $0.phase != .idle } ?? false }

    /// Answers a press on the button: finds the position where access is allowed, and otherwise
    /// says why it cannot. The system never asks for access from here. A second press closes the
    /// note that explains it.
    func press(_ context: PositionContext) async {
        if note == .ask { return clearNote() }
        await context.access.refresh()
        await answer(context, unasked: .ask)
    }

    /// Asks the system for access from the note, then finds the position if the musician allows it.
    func continueToQuestion(_ context: PositionContext) async {
        note = nil
        await context.access.requestAccess()
        await answer(context, unasked: nil)
    }

    /// Finds the position where access is allowed, and otherwise says why it cannot. `unasked` is the
    /// note for access the system has not asked for yet.
    private func answer(_ context: PositionContext, unasked: PositionNote?) async {
        guard !Task.isCancelled else { return }
        switch context.access.status {
        case .notDetermined: note = unasked
        case .off: note = .off
        case .allowed: await find(context)
        }
    }

    private func find(_ context: PositionContext) async {
        let search = WorkRunner()
        self.search = search
        // The search itself throws nothing: no position is an answer.
        try? await search.run(closesOnSuccess: true) {
            let position = await context.device.currentLocation()
            guard !Task.isCancelled else { return }
            if let position {
                self.note = nil
                context.map.show(position: position)
            } else {
                self.note = context.access.isOff ? .off : .notFound
            }
        }
    }

    func clearNote() {
        note = nil
    }

    #if os(macOS)
        /// The click that closed the note's popover.
        @ObservationIgnored private var closingClick: Int?

        /// Clears the note as its popover closes, by itself or not. `click` is the number of the
        /// click under way, if any.
        func noteClosed(byClick click: Int?) {
            clearNote()
            closingClick = click
        }

        /// Whether a press on the button is the end of the click that closed the note, which must
        /// not open it again. A popover closes itself as the pointer goes down anywhere outside it,
        /// the button included.
        func isEndOfClosing(click: Int?) -> Bool {
            defer { closingClick = nil }
            return click != nil && click == closingClick
        }
    #endif

    /// Runs one press or answer in place of the one under way. Does nothing during a search, which
    /// the button already shows.
    func run(_ step: @escaping @MainActor (PositionFinder) async -> Void) async {
        guard !isSearching else { return }
        work?.cancel()
        let next = Task { await step(self) }
        work = next
        await next.value
    }

    /// Stops the search as the map goes out of sight, so a late position never moves it.
    func stop() {
        work?.cancel()
        work = nil
        search?.cancel()
        search = nil
        note = nil
    }
}

/// The button over the map that moves it to where the musician is. MapKit's own button asks the
/// system for access with no word of why, so the app draws this one.
struct PositionButton: View {
    let finder: PositionFinder
    let map: RecordingsMapModel

    @Environment(\.locationAccess) private var access
    @Environment(\.locationProvider) private var device
    @Environment(\.mapIsOnShow) private var isOnShow

    var body: some View {
        ZStack {
            if let access, let device {
                let context = PositionContext(access: access, device: device, map: map)
                // Not an `AsyncButton`, since the note's Continue starts the same search.
                Button {
                    #if os(macOS)
                        guard !finder.isEndOfClosing(click: NSApp.currentEvent?.clickNumber) else { return }
                    #endif
                    Task { await finder.run { await $0.press(context) } }
                } label: {
                    WorkingLabel(phase: finder.search?.phase ?? .idle) {
                        Label(PositionText.button, systemImage: "location")
                            .labelStyle(.iconOnly)
                    }
                }
                .workState(finder.search)
                .mapGlyphButton()
                #if os(macOS)
                    .help(PositionText.button)
                    .modifier(PositionPopover(finder: finder, map: map))
                #endif
                .onChange(of: access.status) {
                    if finder.note == .off, !access.isOff { finder.clearNote() }
                }
            }
        }
        .onDisappear { finder.stop() }
        .onChange(of: isOnShow) {
            if !isOnShow { finder.stop() }
        }
        .onChange(of: map.openings) { finder.clearNote() }
    }
}

/// Buttons across the top of a map, trailing unless a `Spacer` parts them.
struct MapControlRow<Controls: View>: View {
    var top = mapControlMargin
    var trailing = Spacing.rowSideInset
    @ViewBuilder let controls: Controls

    var body: some View {
        HStack(alignment: .top, spacing: 8) { controls }
            .padding(.top, top)
            .padding(.leading, Spacing.rowSideInset)
            .padding(.trailing, trailing)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
    }
}

/// The buttons of a screen that has no bar, over the map at the right of its list on a phone held
/// sideways: `buttons` in one group, then the account button where the shell has one.
struct MapToolbar<Buttons: View>: View {
    @ViewBuilder let buttons: Buttons

    @Environment(\.showAccount) private var showAccount

    var body: some View {
        GeometryReader { geometry in
            MapControlRow(
                top: mapToolbarMargin,
                trailing: PhoneStyle.sidewaysControlInset(safeArea: geometry.safeAreaInsets.trailing)
            ) {
                SyncBadgeItem(hidesWhileSelecting: true)
                    .frame(minHeight: minimumTapTarget)
                HStack(spacing: 0) { buttons }
                    .labelStyle(.iconOnly)
                    .modifier(GlassCapsule())
                #if os(iOS)
                    if let showAccount { AccountButton { showAccount() } }
                #endif
            }
        }
    }
}

/// The space over the buttons at the top of a map.
let mapControlMargin: CGFloat = 12
/// The space over the screen's own buttons, on a map that has them above its controls.
let mapToolbarMargin: CGFloat = 10
/// How far those buttons reach down.
let mapToolbarReach = mapToolbarMargin + minimumTapTarget
#if os(iOS)
    /// How far those buttons reach down, for the map to keep its pins clear of them.
    let mapControlReach = mapControlMargin + minimumTapTarget
#else
    /// The Mac's pane bar is in the map's safe area, so its pins are clear of it already.
    let mapControlReach: CGFloat = 0
#endif

#if os(macOS)
    extension NSEvent {
        /// The number a click's press and release share. Nil for any other event, for which AppKit
        /// raises an exception when asked.
        fileprivate var clickNumber: Int? {
            type == .leftMouseDown || type == .leftMouseUp ? eventNumber : nil
        }
    }

    /// What the map says, in a popover at its position button.
    private struct PositionPopover: ViewModifier {
        let finder: PositionFinder
        let map: RecordingsMapModel

        @AccessibilityFocusState private var isTextFocused: Bool
        /// Holds true, its only value, while the button has the keyboard.
        @FocusState private var buttonFocus: Bool?
        @State private var focusReturn = PopoverFocusReturn()

        func body(content: Content) -> some View {
            content
                .macFocusTarget($buttonFocus, equals: true)
                .takesFocusBack($focusReturn) { buttonFocus = true }
                .popover(
                    isPresented: isPresented, attachmentAnchor: .rect(.bounds), arrowEdge: PageStyle.popoverArrowEdge
                ) {
                    if let note = finder.note {
                        PositionNoteContent(note: note, finder: finder, map: map, isFocused: $isTextFocused)
                            .frame(width: 290)
                            .closesOnEscape($focusReturn) { finder.clearNote() }
                            .onAppear {
                                Task { isTextFocused = true }
                            }
                    }
                }
        }

        private var isPresented: Binding<Bool> {
            Binding {
                finder.note != nil
            } set: {
                if !$0 { finder.noteClosed(byClick: NSApp.currentEvent?.clickNumber) }
            }
        }
    }
#else
    /// What the map says under its position button. It lies over an open place's panel.
    struct MapNote: View {
        let finder: PositionFinder
        let map: RecordingsMapModel
        var trailing = Spacing.rowSideInset

        var body: some View {
            PositionNoteCard(finder: finder, map: map)
                .padding(.top, mapControlReach + 8)
                .padding(.bottom, 8)
                .padding(.leading, Spacing.rowSideInset)
                .padding(.trailing, trailing)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        }
    }

    /// What the map says, as a card over the map.
    private struct PositionNoteCard: View {
        let finder: PositionFinder
        let map: RecordingsMapModel

        @AccessibilityFocusState private var isFocused: Bool
        @ScaledMetric(relativeTo: .body) private var width: CGFloat = 300

        var body: some View {
            ZStack {
                if let note = finder.note {
                    let content = PositionNoteContent(note: note, finder: finder, map: map, isFocused: $isFocused)
                    ViewThatFits(in: .vertical) {
                        content
                        ScrollView { content }
                    }
                    .frame(maxWidth: width)
                    .floatingCard(radius: 20)
                    .accessibilityElement(children: .contain)
                    .accessibilityAction(.escape) { finder.clearNote() }
                    .phoneTransition(.opacity)
                }
            }
            .phoneAnimation(Motion.state, value: finder.note)
            .onChange(of: finder.note) { _, note in
                guard note != nil else { return }
                // A turn later, once the card is there to take it.
                Task { isFocused = true }
            }
        }
    }
#endif

/// Why the map wants the position, or why it cannot show it.
private struct PositionNoteContent: View {
    let note: PositionNote
    let finder: PositionFinder
    let map: RecordingsMapModel
    let isFocused: AccessibilityFocusState<Bool>.Binding

    @Environment(\.locationAccess) private var access
    @Environment(\.locationProvider) private var device
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch note {
            case .ask:
                VStack(alignment: .leading, spacing: 4) {
                    Text(PositionText.noteTitle)
                        .font(PageStyle.sectionHeading)
                        .foregroundStyle(Palette.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityFocused(isFocused)
                    Text(PositionText.noteBody)
                        .font(PageStyle.secondary)
                        .foregroundStyle(Palette.textSecondary)
                }
                Button(RecordSheetModel.continueToLocation) {
                    guard let access, let device else { return }
                    let context = PositionContext(access: access, device: device, map: map)
                    Task { await finder.run { await $0.continueToQuestion(context) } }
                }
                .buttonStyle(.filled)
                #if os(macOS)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                #endif
            case .off:
                message(PositionText.off)
                if let url = LocationAccess.settingsURL {
                    Button(LocationAccessText.openSettings) { openURL(url) }
                        .buttonStyle(.tinted)
                }
            case .notFound:
                message(PlaceSearchText.noCurrentLocation)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(PageStyle.body)
            .foregroundStyle(Palette.textPrimary)
            .accessibilityFocused(isFocused)
    }
}
