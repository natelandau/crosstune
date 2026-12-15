import SwiftUI
import Testing

@testable import CrosstuneUI

struct AttributeEditorTests {
    typealias Ending = AttributeEditSession<String>.Ending

    private static let saving: [Ending] = [.picked, .dismissed, .done, .swipedDown, .unmounted]
    private static let discarding: [Ending] = [.escaped]

    /// An editor with no text field opens with focus on a stop of its own, so Escape reaches it.
    /// Learned On opens on its calendar, set or not, with no date field between.
    @Test(arguments: [
        (AttributeID.status, false), (.key, false), (.timeSignature, false), (.isCrooked, false),
        (.learnedOn, false), (.tuning("violin"), true), (.genre, true), (.alternateTitles, true),
    ])
    func anEditorOpensOnATextFieldOnlyWhenItHasOne(id: AttributeID, expected: Bool) {
        #expect(id.editorLayout.opensOnTextField == expected)
    }

    /// A fitted sheet opens at its measured height, and full height until it is measured.
    @Test(arguments: [(CGFloat?.none, false), (0, false), (420, true)])
    func aFittedSheetOpensAtItsContentHeight(contentHeight: CGFloat?, fits: Bool) {
        let expected: Set<PresentationDetent> = fits ? [.height(contentHeight ?? 0)] : [.large]
        #expect(FittedSheet.detents(contentHeight: contentHeight) == expected)
    }

    @Test func everyEndingButEscapeIsListed() {
        #expect(Set(Self.saving + Self.discarding) == Set(Ending.allCases))
    }

    @Test(arguments: saving)
    func aSavingEndingReturnsTheChangedDraft(_ ending: Ending) {
        var session = AttributeEditSession.text("Reel")
        session.draft = "Jig"
        #expect(session.end(ending) == "Jig")
    }

    @Test(arguments: discarding)
    func escapeDiscardsTheDraft(_ ending: Ending) {
        var session = AttributeEditSession.text("Reel")
        session.draft = "Jig"
        #expect(session.end(ending) == nil)
    }

    @Test(arguments: saving)
    func anUnchangedDraftWritesNothing(_ ending: Ending) {
        var session = AttributeEditSession.text("Reel")
        #expect(session.end(ending) == nil)
    }

    @Test func theDraftSavesTrimmed() {
        var session = AttributeEditSession.text("Reel")
        session.draft = "  Jig \n"
        #expect(session.end(.done) == "Jig")
    }

    @Test func aDraftThatDiffersOnlyInSpaceWritesNothing() {
        var session = AttributeEditSession.text("Reel")
        session.draft = " Reel  "
        #expect(session.end(.dismissed) == nil)
    }

    @Test func aStoredValueWithSpaceStillComparesTrimmed() {
        var session = AttributeEditSession.text(" Reel ")
        session.draft = "Reel"
        #expect(session.end(.done) == nil)
    }

    @Test func clearingAFactSavesTheEmptyValue() {
        var session = AttributeEditSession.text("Reel")
        session.draft = "   "
        #expect(session.end(.done) == "")
    }

    @Test func aNonTextValueComparesAsItIs() {
        var session = AttributeEditSession(stored: false)
        session.draft = true
        #expect(session.end(.picked) == true)
        var unchanged = AttributeEditSession(stored: ["dorian"])
        #expect(unchanged.end(.done) == nil)
    }

    /// The content's disappearance follows every explicit ending, so it must save nothing more.
    @Test(arguments: saving + discarding)
    func theDisappearanceAfterAnEndingSavesNothing(_ ending: Ending) {
        var session = AttributeEditSession.text("Reel")
        session.draft = "Jig"
        _ = session.end(ending)
        #expect(session.end(.unmounted) == nil)
        #expect(session.end(.dismissed) == nil)
        #expect(session.isEnded)
    }

    @Test func aDraftTypedAfterTheEndSavesNothing() {
        var session = AttributeEditSession.text("Reel")
        _ = session.end(.done)
        session.draft = "Jig"
        #expect(session.end(.dismissed) == nil)
    }

    /// The editor's sequence: an explicit ending, then the disappearance every closing brings.
    private func commits(_ ending: Ending, picked: String? = nil, draft: String = "Jig") -> [String] {
        var session = AttributeEditSession.text("Reel")
        session.draft = draft
        var committed: [String] = []
        session.end(ending, picked: picked) { committed.append($0) }
        session.end(.leaving(stillPresented: false, asSheet: false)) { committed.append($0) }
        return committed
    }

    @Test func doneThenTheDisappearanceCommitsOnce() {
        #expect(commits(.done) == ["Jig"])
    }

    @Test func aPickThenTheDisappearanceCommitsThePickOnce() {
        #expect(commits(.picked, picked: "Hornpipe") == ["Hornpipe"])
    }

    @Test(arguments: discarding)
    func escapeThenTheDisappearanceCommitsNothing(_ ending: Ending) {
        #expect(commits(ending).isEmpty)
    }

    @Test func aDisappearanceAloneCommitsTheDraftOnce() {
        var session = AttributeEditSession.text("Reel")
        session.draft = "Jig"
        var committed: [String] = []
        session.end(.leaving(stillPresented: true, asSheet: false)) { committed.append($0) }
        session.end(.leaving(stillPresented: false, asSheet: false)) { committed.append($0) }
        #expect(committed == ["Jig"])
    }

    @Test func aPickOfTheStoredValueCommitsNothing() {
        #expect(commits(.picked, picked: "Reel").isEmpty)
    }

    @Test func theDisappearanceNamesHowTheEditorLeft() {
        #expect(Ending.leaving(stillPresented: true, asSheet: true) == .unmounted)
        #expect(Ending.leaving(stillPresented: true, asSheet: false) == .unmounted)
        #expect(Ending.leaving(stillPresented: false, asSheet: true) == .swipedDown)
        #expect(Ending.leaving(stillPresented: false, asSheet: false) == .dismissed)
    }
}
