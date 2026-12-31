import CrosstuneDesign
import SwiftUI

/// How many views are covering some part of the shell. It counts claims rather than holding a
/// flag, so one cover leaving never uncovers the shell under another arriving.
@MainActor
@Observable
final class ShellCover {
    private var claims = 0

    var isCovered: Bool { claims > 0 }

    func claim() {
        claims += 1
    }

    func release() {
        claims = max(0, claims - 1)
    }
}

extension EnvironmentValues {
    /// Covers the tab bar's record slot on iPhone and iPad, which is disabled while a sheet or dialog is up
    /// or a screen is selecting. Supplied by the shell; nil outside it.
    @Entry var recordCover: ShellCover?
    /// Counts the sheets, dialogs, and file pickers up over the shell, so a menu command that
    /// would open another is disabled meanwhile. Supplied by the shell; nil outside it.
    @Entry var openSheets: ShellCover?
    /// Counts the screens that are selecting, whose toolbar replaces the commands that make
    /// things. Supplied by the shell; nil outside it.
    @Entry var selecting: ShellCover?
    /// Counts the undo banners that screens show, which the shell's own banner waits out. Supplied
    /// by the shell; nil outside it.
    @Entry var undoBanners: ShellCover?
    /// Whether the shell's window is regular width. A sheet's own environment carries the
    /// presentation's size class rather than the window's, so the shell hands the window's down.
    @Entry var windowIsRegular = false
    #if os(iOS)
        /// The size of the shell's window, which a sheet over it cannot measure. Supplied by the shell;
        /// zero outside it.
        @Entry var windowSize = CGSize.zero
    #endif
}

extension View {
    /// Marks this view as a sheet over the shell while it shows: the record slot and the menu
    /// commands that open sheets are disabled. In a regular-width iOS window the sheet is a
    /// centered form rather than page-sized.
    func shellSheet() -> some View {
        #if os(iOS)
            shellSheet(regularSize: .form)
        #else
            claimsShellAsSheet()
        #endif
    }

    #if os(iOS)
        /// A ``shellSheet()`` with a size of its own in a regular-width window, for content that a
        /// form is too narrow for.
        func shellSheet(regularSize: ShellSheetSize) -> some View {
            claimsShellAsSheet()
                .modifier(ShellSheetSizing(size: regularSize))
                .presentationBackground(Palette.pageBackground)
        }
    #endif

    /// A ``shellSheet()`` as tall as its content, `contentHeight` with its bars, so nothing in it
    /// sits below the fold. Full height where the screen is shorter than that, and until the
    /// content is measured.
    func fittedHeightSheet(contentHeight: CGFloat?) -> some View {
        presentationDetents(FittedSheet.detents(contentHeight: contentHeight))
            .claimsShellAsSheet()
            #if os(iOS)
                .presentationBackground(Palette.pageBackground)
            #endif
    }

    /// A ``shellSheet()`` that opens part way and drags to full height.
    func partHeightSheet() -> some View {
        presentationDetents([.medium, .large])
            .claimsShellAsSheet()
            #if os(iOS)
                .presentationBackground(Palette.pageBackground)
            #endif
    }

    private func claimsShellAsSheet() -> some View {
        // The record slot comes back as the sheet starts down rather than once it has gone, so
        // the bar is whole when the sheet clears it.
        modifier(Covers(cover: \.recordCover, isCovering: true, endsAsDismissed: true))
            .modifier(Covers(cover: \.openSheets, isCovering: true))
            .resetsSurfaceEnvironment()
    }

    /// Covers the shell while `isPresenting` is true and this view shows. Put it on the view that
    /// presents a dialog, alert, file picker, or share sheet, which have no root view of their own
    /// to mark.
    func coversShell(_ isPresenting: Bool) -> some View {
        modifier(Covers(cover: \.recordCover, isCovering: isPresenting))
            .modifier(Covers(cover: \.openSheets, isCovering: isPresenting))
    }

    /// Disables the shell's menu commands while `isRequesting` is true and this view shows. Put
    /// it on the view that asks for a sheet whose root claims the shell only once it shows, to
    /// close the gap in between. The record slot is left to the sheet, which hands it back as
    /// the sheet starts down rather than once it has gone.
    func coversShellMenus(_ isRequesting: Bool) -> some View {
        modifier(Covers(cover: \.openSheets, isCovering: isRequesting))
    }

    /// Marks this screen as selecting while `isSelecting` is true: the record slot and record
    /// button give way to the selection's toolbar, and New tune is disabled.
    func claimsSelection(_ isSelecting: Bool) -> some View {
        modifier(Covers(cover: \.recordCover, isCovering: isSelecting))
            .modifier(Covers(cover: \.selecting, isCovering: isSelecting))
    }

    /// Marks this screen as showing its own undo banner while `isShowing` is true.
    func claimsUndoBanner(_ isShowing: Bool) -> some View {
        modifier(Covers(cover: \.undoBanners, isCovering: isShowing))
    }
}

/// Whether a view holds its claim on a cover: only while it shows and wants to cover.
struct CoverClaim: Equatable {
    enum Change: Equatable {
        case claim
        case release
    }

    private(set) var isShown = false
    private(set) var isCovering: Bool
    private(set) var isClaimed = false

    init(isCovering: Bool) {
        self.isCovering = isCovering
    }

    /// The claim to make or give back after the view appears or disappears, or its wish to
    /// cover changes. Nil when nothing changes.
    mutating func update(isShown: Bool? = nil, isCovering: Bool? = nil) -> Change? {
        if let isShown { self.isShown = isShown }
        if let isCovering { self.isCovering = isCovering }
        let wanted = self.isShown && self.isCovering
        guard wanted != isClaimed else { return nil }
        isClaimed = wanted
        return wanted ? .claim : .release
    }
}

/// Holds one claim on a cover while `isCovering` is true and the view shows. With
/// `endsAsDismissed`, the claim ends as the presentation holding the view starts to leave,
/// where `onDisappear` comes only once it has gone.
private struct Covers: ViewModifier {
    private let isCovering: Bool
    private let endsAsDismissed: Bool

    @Environment private var cover: ShellCover?
    @State private var claim: CoverClaim
    @State private var isLeaving = false

    init(cover: KeyPath<EnvironmentValues, ShellCover?>, isCovering: Bool, endsAsDismissed: Bool = false) {
        _cover = Environment(cover)
        _claim = State(initialValue: CoverClaim(isCovering: isCovering))
        self.isCovering = isCovering
        self.endsAsDismissed = endsAsDismissed
    }

    private var wantsCover: Bool {
        isCovering && !isLeaving
    }

    func body(content: Content) -> some View {
        content
            #if os(iOS)
                .background {
                    if endsAsDismissed {
                        LeavingWatch { isLeaving = $0 }
                    }
                }
            #endif
            .onAppear { apply(claim.update(isShown: true, isCovering: wantsCover)) }
            .onDisappear { apply(claim.update(isShown: false)) }
            .onChange(of: wantsCover) { apply(claim.update(isCovering: wantsCover)) }
    }

    private func apply(_ change: CoverClaim.Change?) {
        switch change {
        case .claim: cover?.claim()
        case .release: cover?.release()
        case nil: break
        }
    }
}

#if os(iOS)
    /// Reports true as the view controller holding this view starts to disappear, as when its
    /// sheet starts down, and false as it starts to appear again, as when a swipe down is let go.
    private struct LeavingWatch: UIViewControllerRepresentable {
        let onChange: @MainActor (Bool) -> Void

        func makeUIViewController(context: Context) -> Controller {
            Controller(onChange: onChange)
        }

        func updateUIViewController(_ controller: Controller, context: Context) {
            controller.onChange = onChange
        }

        final class Controller: UIViewController {
            var onChange: @MainActor (Bool) -> Void

            init(onChange: @escaping @MainActor (Bool) -> Void) {
                self.onChange = onChange
                super.init(nibName: nil, bundle: nil)
            }

            @available(*, unavailable)
            required init?(coder: NSCoder) {
                fatalError("init(coder:) is not supported")
            }

            override func viewWillAppear(_ animated: Bool) {
                super.viewWillAppear(animated)
                onChange(false)
            }

            override func viewWillDisappear(_ animated: Bool) {
                super.viewWillDisappear(animated)
                onChange(true)
            }
        }
    }
#endif

/// When each menu command can act, from what covers the shell.
enum MenuCommandAvailability {
    /// New tune opens its draft, unless a sheet or dialog is up, or a screen is selecting.
    static func newTune(sheetsOpen: Bool, selecting: Bool) -> Bool {
        !sheetsOpen && !selecting
    }

    /// New list opens its sheet, unless a sheet or dialog is up.
    static func newList(sheetsOpen: Bool) -> Bool {
        !sheetsOpen
    }

    /// Find focuses the search field of a screen on show, unless a sheet or dialog is up.
    static func find(isShown: Bool, sheetsOpen: Bool) -> Bool {
        isShown && !sheetsOpen
    }

    /// Sort By sorts the screen on show, unless a sheet or dialog is up or the screen is
    /// selecting.
    static func sort(isShown: Bool, sheetsOpen: Bool, selecting: Bool = false) -> Bool {
        isShown && !sheetsOpen && !selecting
    }

    /// Show Recordings As acts as Sort By does, where the recordings can show on a map.
    static func recordingsView(hasMap: Bool, isShown: Bool, sheetsOpen: Bool, selecting: Bool) -> Bool {
        hasMap && sort(isShown: isShown, sheetsOpen: sheetsOpen, selecting: selecting)
    }

    /// Select tunes enters the selection of the screen on show, unless a sheet or dialog is up,
    /// the screen is already selecting, or it shows no tune to select.
    static func select(isShown: Bool, sheetsOpen: Bool, selecting: Bool, hasRows: Bool) -> Bool {
        isShown && !sheetsOpen && !selecting && hasRows
    }

    /// Record opens its sheet, unless a sheet or dialog is up, a screen is selecting, a recording is
    /// already asked for, or some window's recording has the microphone.
    static func record(sheetsOpen: Bool, selecting: Bool, recordingPending: Bool, capturing: Bool) -> Bool {
        !sheetsOpen && !selecting && !recordingPending && !capturing
    }

    /// The player's commands and the destination commands act unless a sheet or dialog is up,
    /// which leaves the keys to it. The recording screen carries its own.
    static func controls(sheetsOpen: Bool) -> Bool {
        !sheetsOpen
    }
}

#if os(iOS)
    /// How large a sheet is in a regular-width window.
    enum ShellSheetSize {
        /// A centered form.
        case form
        /// The system's wider page.
        case page
    }

    /// Hands the size of the shell's window down as `windowSize`. A modifier of its own, so a resize
    /// does not run the shell's whole body at each step.
    struct WindowSizeSupply: ViewModifier {
        @State private var windowSize = CGSize.zero

        func body(content: Content) -> some View {
            content
                .environment(\.windowSize, windowSize)
                .onGeometryChange(for: CGSize.self) { geometry in
                    // With the safe area, so the keyboard does not change it.
                    let insets = geometry.safeAreaInsets
                    return CGSize(
                        width: geometry.size.width + insets.leading + insets.trailing,
                        height: geometry.size.height + insets.top + insets.bottom)
                } action: {
                    windowSize = $0
                }
        }
    }

    /// Sizes a sheet in a regular-width window; compact keeps the system's full height. A
    /// full-screen cover ignores the sizing.
    private struct ShellSheetSizing: ViewModifier {
        let size: ShellSheetSize

        @Environment(\.windowSize) private var windowSize

        // The same sizing in every window. One that changes with the size class reaches a sheet too
        // late when the window widens, and a second branch would lose what was typed in the sheet.
        func body(content: Content) -> some View {
            content.presentationSizing(WindowPresentationSizing(size: size, windowSize: windowSize))
        }
    }

    private struct WindowPresentationSizing: PresentationSizing {
        let size: ShellSheetSize
        /// Not read. The system asks an open sheet for its size again only when its sizing is another
        /// value, not when the window turns or changes its size.
        let windowSize: CGSize

        func proposedSize(for root: PresentationSizingRoot, context: PresentationSizingContext) -> ProposedViewSize {
            switch size {
            case .form: FormPresentationSizing.form.proposedSize(for: root, context: context)
            case .page: PagePresentationSizing.page.proposedSize(for: root, context: context)
            }
        }
    }
#endif

/// How tall a sheet that fits its content opens.
enum FittedSheet {
    /// The sheet's one height: its content's, which the system holds to the screen's height, or
    /// full height while the content is unmeasured.
    static func detents(contentHeight: CGFloat?) -> Set<PresentationDetent> {
        guard let contentHeight, contentHeight > 0 else { return [.large] }
        return [.height(contentHeight)]
    }
}
