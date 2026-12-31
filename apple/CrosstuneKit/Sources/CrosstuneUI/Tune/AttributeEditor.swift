import CrosstuneAnalytics
import CrosstuneDesign
import SwiftUI

/// One in-place edit of an attribute: the value the editor opened on, the draft typed or picked since,
/// and the one save it may make.
struct AttributeEditSession<Value: Equatable> {
    /// How an edit ends. Every ending saves the draft but Escape, so typed text is never thrown
    /// away silently.
    enum Ending: CaseIterable {
        case picked
        /// A click outside the popover.
        case dismissed
        case done
        case swipedDown
        /// The editor went away with no dismissal, as when the detail column swaps tunes.
        case unmounted
        case escaped

        var saves: Bool { self != .escaped }

        /// How the editor left when nothing ended it first: still presented means the page took
        /// it away rather than a dismissal.
        static func leaving(stillPresented: Bool, asSheet: Bool) -> Self {
            if stillPresented { return .unmounted }
            return asSheet ? .swipedDown : .dismissed
        }
    }

    var draft: Value
    /// The value the editor opened on, or the last one it saved while staying open.
    private(set) var stored: Value
    /// Set by the first ending, so the dismissal that follows a pick, Done, or Escape saves
    /// nothing more.
    private(set) var isEnded = false
    private let normalize: (Value) -> Value
    private let willEnd: ((_ draft: inout Value, _ saves: Bool) -> Void)?

    /// - Parameter willEnd: Runs once as the edit ends, before the draft is compared, with
    ///   whether the ending saves: for a body that holds input outside the draft, such as a name
    ///   typed but not yet added, which a save takes into the draft and a discard drops.
    init(
        stored: Value, normalize: @escaping (Value) -> Value = { $0 },
        willEnd: ((_ draft: inout Value, _ saves: Bool) -> Void)? = nil
    ) {
        self.stored = stored
        self.normalize = normalize
        self.willEnd = willEnd
        draft = stored
    }

    /// Ends the edit. The value to save, normalized; nil when the ending discards, the draft
    /// matches the stored value, or the edit has already ended.
    mutating func end(_ how: Ending) -> Value? {
        guard !isEnded else { return nil }
        isEnded = true
        willEnd?(&draft, how.saves)
        guard how.saves else { return nil }
        let value = normalize(draft)
        return isChange(value, from: stored) ? value : nil
    }

    /// Saves `value` with the editor left open, for a choice that writes while the rest of the
    /// attribute is still being set. The value to save, normalized; nil when it matches the stored
    /// value or the edit has ended. Either way it becomes the stored value, so a later ending
    /// compares against what was saved, and changing it back saves again.
    mutating func save(_ value: Value) -> Value? {
        guard !isEnded else { return nil }
        draft = value
        let normalized = normalize(value)
        defer { stored = value }
        return isChange(value, from: stored) ? normalized : nil
    }

    /// Whether `value` saves as anything other than `stored` does.
    func isChange(_ value: Value, from stored: Value) -> Bool {
        normalize(value) != normalize(stored)
    }

    /// Goes back to `stored`, the value still in the database after the last save failed, so the
    /// next save or ending returns the draft again.
    mutating func saveFailed(keeping stored: Value) {
        self.stored = stored
    }

    /// Ends the edit, taking `picked` as the draft when given, and hands a value to save to
    /// `commit`. The editor ends every way through here, so a later ending commits nothing.
    mutating func end(_ how: Ending, picked: Value? = nil, commit: (Value) -> Void) {
        if let picked { draft = picked }
        if let value = end(how) { commit(value) }
    }
}

extension AttributeEditSession where Value == String {
    /// A typed attribute, compared and saved after the trim the tune form applies.
    static func text(_ stored: String) -> Self {
        Self(stored: stored) { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    }
}

/// Writes one save of an attribute. True once the value is in the database.
///
/// `stored` is the value the last successful write left, or the one the editor opened on, so a write
/// can keep the parts left alone.
typealias AttributeCommit<Value> = @MainActor (_ value: Value, _ stored: Value) async -> Bool

/// One opening of an attribute's editor: its session, and the writes its saves make, one at a time. A
/// save whose write fails goes out again with the next save or as the editor closes.
@MainActor @Observable
final class AttributeEditorModel<Value: Equatable> {
    var session: AttributeEditSession<Value>
    /// The value the last successful write left, or the one the editor opened on.
    @ObservationIgnored private var written: Value
    @ObservationIgnored private var lastWrite: Task<Void, Never>?
    @ObservationIgnored private var writesLeft = 0

    init(session: AttributeEditSession<Value>) {
        self.session = session
        written = session.stored
    }

    /// Saves `value` with the editor left open.
    func save(_ value: Value, commit: @escaping AttributeCommit<Value>) {
        if let saved = session.save(value) { write(saved, commit: commit) }
    }

    /// Ends the edit, taking `picked` as the draft when given.
    func end(
        _ how: AttributeEditSession<Value>.Ending, picked: Value? = nil, commit: @escaping AttributeCommit<Value>
    ) {
        var saved: Value?
        session.end(how, picked: picked) { saved = $0 }
        // Never inside the closure: the write reads the session, which `end` is still changing there.
        if let saved { write(saved, commit: commit) }
    }

    /// Waits until every save so far is written or has failed.
    func settleWrites() async {
        while writesLeft > 0, let lastWrite { await lastWrite.value }
    }

    /// Each write waits for the one before it, since what it must carry depends on whether that one
    /// succeeded.
    private func write(_ value: Value, commit: @escaping AttributeCommit<Value>) {
        let previous = lastWrite
        writesLeft += 1
        // Immediate, so a form row that sets its own value has it before the editor is gone.
        lastWrite = Task.immediate {
            if let previous { await previous.value }
            // The value can be back to the stored one after a failed write.
            let isWritten = session.isChange(value, from: written) ? await commit(value, written) : true
            writesLeft -= 1
            if isWritten {
                written = value
            } else if writesLeft == 0 {
                session.saveFailed(keeping: written)
            }
        }
    }
}

/// How an attribute's editor shows: a popover at the row, or a sheet where the window is compact.
enum AttributeEditorPresentation {
    /// A compact width takes the sheet, and so does a compact height, which only a phone in
    /// landscape has, so a phone takes the sheet even at a regular width.
    static func presentsAsSheet(compactWidth: Bool, compactHeight: Bool) -> Bool {
        compactWidth || compactHeight
    }

    /// The edge the popover's arrow sits on. On iPad the system picks it, so a row low on the
    /// screen opens its editor above rather than in the little room under it.
    static var popoverArrowEdge: Edge? {
        #if os(iOS)
            nil
        #else
            PageStyle.popoverArrowEdge
        #endif
    }
}

/// How an editor's body asks to be presented. Each editor body declares its own, so a row that
/// opens it passes the body's choice rather than flags of its own.
struct AttributeEditorLayout: Equatable {
    /// The editor opens holding a text field, which takes focus as it opens. One with none
    /// opens with focus on a stop of its own on the Mac, so Escape reaches the editor.
    let opensOnTextField: Bool
    /// The popover scrolls when the editor is taller than the room beside its row, as at a
    /// large text size. A text field's editor never does: the keyboard changes the room as it
    /// opens.
    let scrollsInPopover: Bool
    /// The sheet opens as tall as the editor rather than part way, for an editor whose last
    /// controls must never sit below the fold.
    let sheetFitsContent: Bool

    /// An editor that opens on a text field.
    static let textField = Self(opensOnTextField: true, scrollsInPopover: false, sheetFitsContent: false)
    /// An editor of choices with no text field.
    static let choices = Self(opensOnTextField: false, scrollsInPopover: true, sheetFitsContent: false)
    /// A calendar, whose Today and Clear Date sit at its foot.
    static let calendar = Self(opensOnTextField: false, scrollsInPopover: true, sheetFitsContent: true)
}

/// What an editor's body works with: the draft, the focus its first field takes, and the ways
/// it ends the edit.
struct AttributeEditorControls<Value: Equatable> {
    let draft: Binding<Value>
    /// Bind the first field's focus to it, so the field takes focus as the editor opens.
    let firstField: FocusState<Bool>.Binding
    fileprivate let finish: (_ how: AttributeEditSession<Value>.Ending, _ picked: Value?) -> Void
    fileprivate let stay: (Value) -> Void

    /// Saves `value` and closes, for a choice from a closed vocabulary or a suggestion.
    func pick(_ value: Value) { finish(.picked, value) }

    /// Saves `value` and leaves the editor open, for a choice such as a key or a capo
    /// instrument's tuning, where more of the attribute is still to set.
    func save(_ value: Value) { stay(value) }

    /// Saves the draft and closes, for Enter in a text field.
    func done() { finish(.done, nil) }
}

extension View {
    /// Edits one attribute in place: a popover at this view on the Mac and in a regular-width iPad
    /// column, a part-height sheet with Done on the iPhone and in a compact iPad column. Every
    /// way it closes saves the draft (a pick, Enter, Done, a click outside, a swipe down, the
    /// window losing focus, or the editor going away with the page); only Escape, in the popover
    /// or the sheet, discards it.
    ///
    /// - Parameters:
    ///   - label: The attribute's label: the sheet's title and the popover's accessible name.
    ///   - session: The edit to start each time the editor opens. A size-class change while it
    ///     is open saves the draft as `.unmounted` and reopens on this value, so build it from
    ///     the model's current stored value rather than one captured earlier.
    ///   - layout: How the editor's body asks to be presented, as the body declares it.
    ///   - onCommit: Writes each save that changes the value, with the normalized value.
    func attributeEditor<Value: Equatable, Body: View>(
        isPresented: Binding<Bool>,
        anchor: PopoverAttachmentAnchor = .rect(.bounds),
        label: String,
        session: AttributeEditSession<Value>,
        layout: AttributeEditorLayout = .textField,
        onCommit: @escaping AttributeCommit<Value>,
        @ViewBuilder content: @escaping (AttributeEditorControls<Value>) -> Body
    ) -> some View {
        modifier(
            AttributeEditorPresenter(
                isPresented: isPresented, anchor: anchor, label: label, session: session, layout: layout,
                onCommit: onCommit, editorBody: content))
    }
}

private struct AttributeEditorPresenter<Value: Equatable, Body: View>: ViewModifier {
    @Binding var isPresented: Bool
    let anchor: PopoverAttachmentAnchor
    let label: String
    let session: AttributeEditSession<Value>
    let layout: AttributeEditorLayout
    let onCommit: AttributeCommit<Value>
    let editorBody: (AttributeEditorControls<Value>) -> Body

    #if os(iOS)
        @Environment(\.horizontalSizeClass) private var sizeClass
        @Environment(\.verticalSizeClass) private var verticalSizeClass
        private var asSheet: Bool {
            AttributeEditorPresentation.presentsAsSheet(
                compactWidth: sizeClass == .compact, compactHeight: verticalSizeClass == .compact)
        }
    #else
        private var asSheet: Bool { false }
    #endif

    func body(content: Content) -> some View {
        // Both presentations stay attached, gated by `asSheet`, so the row keeps its identity as the
        // column changes size class.
        content
            .popover(
                isPresented: shown(!asSheet), attachmentAnchor: anchor,
                arrowEdge: AttributeEditorPresentation.popoverArrowEdge
            ) {
                AttributeEditorSurface(
                    style: .popover, isPresented: $isPresented, label: label, session: session,
                    layout: layout, onCommit: onCommit, editorBody: editorBody
                )
                .presentationCompactAdaptation(.popover)
            }
            .sheet(isPresented: shown(asSheet)) {
                AttributeEditorSurface(
                    style: layout.sheetFitsContent ? .fittedSheet : .sheet, isPresented: $isPresented, label: label,
                    session: session, layout: layout, onCommit: onCommit, editorBody: editorBody)
            }
    }

    private func shown(_ here: Bool) -> Binding<Bool> {
        Binding {
            here && isPresented
        } set: {
            if here { isPresented = $0 }
        }
    }
}

/// The editor's root, which holds the session for one opening. A fresh opening builds a fresh
/// surface, so each opening commits at most once.
private struct AttributeEditorSurface<Value: Equatable, Body: View>: View {
    enum Style {
        case popover
        case sheet
        /// A sheet as tall as its content, for an editor whose last controls must never sit
        /// below the fold.
        case fittedSheet
    }

    let style: Style
    @Binding var isPresented: Bool
    let label: String
    let layout: AttributeEditorLayout
    let onCommit: AttributeCommit<Value>
    let editorBody: (AttributeEditorControls<Value>) -> Body

    @State private var model: AttributeEditorModel<Value>
    @FocusState private var firstFieldFocused: Bool
    /// The editor's own height, and the navigation bar's over it, for a fitted sheet.
    @State private var editorHeight: CGFloat?
    /// The editor's own size in a popover that can scroll.
    @State private var popoverSize: CGSize?
    @State private var sheetInsets: CGFloat = 0

    init(
        style: Style, isPresented: Binding<Bool>, label: String, session: AttributeEditSession<Value>,
        layout: AttributeEditorLayout, onCommit: @escaping AttributeCommit<Value>,
        editorBody: @escaping (AttributeEditorControls<Value>) -> Body
    ) {
        self.style = style
        _isPresented = isPresented
        self.label = label
        self.layout = layout
        self.onCommit = onCommit
        self.editorBody = editorBody
        _model = State(initialValue: AttributeEditorModel(session: session))
    }

    var body: some View {
        surface
            #if os(macOS)
                // With no text field, focus opens on a stop that draws nothing, so Escape reaches
                // the editor and discards the draft rather than the popover closing and saving it.
                .macOpensUnfocused(!layout.opensOnTextField)
            #endif
            .opensFocused(on: $firstFieldFocused)
            // Every way the editor leaves ends here, the explicit endings included; those have
            // already ended the session, so this one saves only a draft nothing else ended.
            .onDisappear {
                end(.leaving(stillPresented: isPresented, asSheet: style != .popover))
            }
            .onKeyPress(.escape, phases: .down) { _ in
                finish(.escaped)
                return .handled
            }
            #if os(macOS)
                // Escape can reach the window as its cancel command rather than as a key press.
                .onExitCommand { finish(.escaped) }
            #endif
    }

    @ViewBuilder private var surface: some View {
        switch style {
        case .popover:
            popoverContent
                .accessibilityElement(children: .contain)
                .accessibilityLabel(label)
        case .sheet:
            sheet.partHeightSheet()
        case .fittedSheet:
            sheet.fittedHeightSheet(
                contentHeight: editorHeight.map { $0 + sheetInsets })
        }
    }

    private var sheet: some View {
        NavigationStack {
            sheetContent
                .navigationTitle(label)
                #if os(iOS)
                    .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ConfirmToolbarItem {
                        Button(AttributeCopy.done) { finish(.done) }
                    }
                }
        }
    }

    @ViewBuilder private var popoverContent: some View {
        #if os(macOS)
            editor.padding(Self.padding)
        #else
            if !layout.scrollsInPopover {
                editor.padding(Self.padding)
            } else {
                // Scrolls rather than running past the screen's edge. One scroll view, asking for
                // the editor's own size, keeps the editor's identity, so a change of room never
                // rebuilds it and loses a browsed month.
                ScrollView {
                    editor
                        .padding(Self.padding)
                        .onGeometryChange(for: CGSize.self) {
                            $0.size
                        } action: {
                            popoverSize = $0
                        }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(idealWidth: popoverSize?.width, idealHeight: popoverSize?.height)
            }
        #endif
    }

    /// On the Mac a sheet sizes to its content, which a scroll view would collapse.
    @ViewBuilder private var sheetContent: some View {
        #if os(macOS)
            editor.padding(Self.padding)
        #else
            ScrollView {
                editor
                    .padding(Self.padding)
                    .onGeometryChange(for: CGFloat.self) {
                        $0.size.height
                    } action: {
                        editorHeight = $0
                    }
            }
            // The navigation bar over the editor. The sheet adds the inset under it itself.
            .onGeometryChange(for: CGFloat.self) {
                $0.safeAreaInsets.top
            } action: {
                sheetInsets = $0
            }
        #endif
    }

    private var editor: some View {
        editorBody(
            AttributeEditorControls(
                draft: $model.session.draft, firstField: $firstFieldFocused, finish: finish, stay: stay)
        )
        .contentMask()
    }

    #if os(macOS)
        private static var padding: CGFloat { 12 }
    #else
        private static var padding: CGFloat { 14 }
    #endif

    private func stay(_ value: Value) {
        model.save(value, commit: onCommit)
    }

    /// Ends the edit and closes; the disappearance that follows finds the session ended.
    private func finish(_ how: AttributeEditSession<Value>.Ending, picked: Value? = nil) {
        end(how, picked: picked)
        isPresented = false
    }

    private func end(_ how: AttributeEditSession<Value>.Ending, picked: Value? = nil) {
        model.end(how, picked: picked, commit: onCommit)
    }
}
