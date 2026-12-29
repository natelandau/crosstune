import CrosstuneCommands
import CrosstuneDesign
import SwiftUI

/// Shows every tune that a source gave, to check and edit before Add, with the questions that Add
/// waits for. A large window also has the columns of the table that the tunes came from.
struct ReviewPage: View {
    let review: ReviewSession
    let model: ImportModel

    var body: some View {
        PhotoBesideReview(model: model) { content }
            .onChange(of: model.leftToChoose) { _, left in
                guard left == 0 else { return }
                var text = AttributedString(ImportCopy.nothingLeftToChoose)
                // It waits for what an answer says about its own tune.
                text.accessibilitySpeechAnnouncementPriority = .low
                AccessibilityNotification.Announcement(text).post()
            }
    }

    private var content: some View {
        #if os(macOS)
            MacReview(review: review, model: model)
        #else
            PhoneReview(review: review, model: model)
        #endif
    }
}

extension ReviewSession {
    /// Whether the page has a question, or says something about the tunings, beside its tunes.
    var hasQuestions: Bool {
        !questions.isEmpty || tuningQuestion != nil || !assumedTunings.isEmpty || !newlyPlayed.isEmpty
    }
}

/// Says at the top of the review that the tunes of a list need a closer look.
struct NotReadByAINote: View {
    let review: ReviewSession

    var body: some View {
        if review.lacksAIReading {
            ImportNoteSection(ImportNote(text: ImportCopy.notReadByAI))
        }
    }
}

/// What to know about the whole import, over its tunes.
struct ReviewNotes: View {
    let review: ReviewSession
    /// Whether there are no tunes only because no column holds the titles, which the page says itself.
    var waitsForTitles = false

    var body: some View {
        let isEmpty = review.rows.isEmpty && !waitsForTitles
        let playlist = isEmpty ? nil : review.playlistService
        if isEmpty || playlist != nil || review.dropped > 0 || (review.showsHelp && !waitsForTitles) {
            ReviewSection {
                if isEmpty { Text(ImportCopy.noTunesFound) }
                if let playlist {
                    Text(ImportCopy.tracks(review.rows.count, from: playlist))
                        .fontWeight(.semibold)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if review.dropped > 0 {
                    Text(playlist == nil ? ImportCopy.overLimitNote : ImportCopy.playlistOverLimitNote)
                        .foregroundStyle(.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if review.showsHelp && !waitsForTitles {
                    ImportHelp(label: ImportCopy.whatCanIPaste, destination: ImportCopy.helpURL)
                }
            }
        }
    }
}

#if os(iOS)
    /// Draws the background of the navigation bar over a second scrolling column, while its content is
    /// under the bar. The system draws it over the first scroll view of a page alone, also with a visible
    /// toolbar background or an empty `safeAreaBar` here.
    private struct SecondColumnBarBackground: ViewModifier {
        @Environment(\.displayScale) private var displayScale
        @State private var isUnderBar = false

        func body(content: Content) -> some View {
            content
                .onScrollGeometryChange(for: Bool.self) {
                    $0.contentOffset.y + $0.contentInsets.top > 0.5
                } action: { _, isUnder in
                    isUnderBar = isUnder
                }
                .overlay(alignment: .top) {
                    // It has no height of its own, and its background fills the safe area above it.
                    Color.clear
                        .frame(height: 0)
                        .background(Palette.groupedSurface.opacity(0.85), ignoresSafeAreaEdges: .top)
                        .background(.ultraThinMaterial, ignoresSafeAreaEdges: .top)
                        .overlay(alignment: .bottom) {
                            Rectangle().fill(Palette.border).frame(height: 1 / displayScale)
                        }
                        .opacity(isUnderBar ? 1 : 0)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
        }
    }

    private struct PhoneReview: View {
        let review: ReviewSession
        let model: ImportModel

        @Environment(\.windowIsRegular) private var windowIsRegular
        @Environment(\.dynamicTypeSize) private var typeSize
        @AccessibilityFocusState private var focusedCheck: String?
        @State private var placement = TableColumnsPlacement()
        @State private var place = TunesPlace()
        @State private var width: CGFloat = 0

        var body: some View {
            HStack(spacing: 0) {
                // The tunes are in this form wherever the questions are, so a field in use keeps its
                // focus and its text.
                GroupedForm {
                    NotReadByAINote(review: review)
                    if !placesQuestionsBeside { questions }
                    tunes
                }
                .environment(place)
                .onChange(of: place.changeCount) { place.follow() }
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in
                    place.keyboardDidShow()
                }
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                    place.keyboardWillHide()
                }
                // Both, since a rotation can change the two by the same amount and still move the page.
                .onScrollGeometryChange(for: [CGFloat].self) {
                    [$0.containerSize.height, $0.contentInsets.bottom]
                } action: { _, _ in
                    place.visibleAreaDidChange()
                }
                .onScrollPhaseChange { before, now in
                    // The page's own scrolls animate, or have no phase.
                    if now == .idle, before != .animating { place.personDidScroll() }
                }
                .onChange(of: review.id, initial: true) {
                    review.onWillChange = { [place] change in place.reviewWillChange(change) }
                }
                if placesQuestionsBeside {
                    GroupedForm { questions }
                        .frame(width: ReviewLayout.questionsWidth)
                        .modifier(SecondColumnBarBackground())
                        // Add waits for them, so VoiceOver comes to them first.
                        .accessibilitySortPriority(1)
                }
            }
            .accessibilityElement(children: .contain)
            .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
            .onChange(of: Set(review.rows.filter(\.included).map(\.key))) { before, now in
                // A check can send its row to another group, where it is a new element.
                let changed = before.symmetricDifference(now)
                guard changed.count == 1, let row = changed.first else { return }
                // VoiceOver leaves the old element only after this update.
                Task { focusedCheck = row }
            }
        }

        private var placesQuestionsBeside: Bool {
            // The largest text needs the whole width.
            windowIsRegular && review.hasQuestions && !typeSize.isAccessibilitySize
                && ReviewLayout.placesQuestionsBeside(width: width)
        }

        @ViewBuilder private var questions: some View {
            if model.leftToChoose > 0 {
                Section {
                    Text(ImportCopy.leftToChoose(model.leftToChoose))
                        .foregroundStyle(.textSecondary)
                }
            }
            // The table of a regular window marks these rows where they are in the list.
            if !windowIsRegular { hardToRead }
            // An answer must reach the review that shows, also when its question looks the same.
            SameNameQuestions(review: review, focusedCheck: windowIsRegular ? nil : $focusedCheck)
                .id(review.id)
            TuningQuestion(review: review)
                .id(review.id)
        }

        @ViewBuilder private var tunes: some View {
            if windowIsRegular, let table = ReviewTable(model, review: review, placement: placement) {
                ReviewNotes(review: review, waitsForTitles: !table.hasTitle)
                ReviewTableSections(table: table, review: review, model: model)
            } else {
                ReviewNotes(review: review)
                if !review.rows.isEmpty {
                    if windowIsRegular {
                        ReviewTunesSection(review: review, pageCount: model.reviewedPageCount)
                    } else {
                        otherTunes
                    }
                }
            }
        }

        @ViewBuilder private var hardToRead: some View {
            let tunes = rowsWithNoQuestion.filter(\.tune.hardToRead)
            if !tunes.isEmpty {
                ReviewSection(ImportCopy.hardToReadHeader(tunes.count)) {
                    ForEach(tunes) { row($0) }
                }
            }
        }

        private var otherTunes: some View {
            let tunes = rowsWithNoQuestion.filter { !$0.tune.hardToRead }
            return ReviewSection(tunes.isEmpty ? nil : ImportCopy.tunesHeader(tunes.count)) {
                ForEach(tunes) { row($0) }
            } accessory: {
                SetForAllLink()
            }
        }

        private var rowsWithNoQuestion: [ReviewRow] {
            let asked = Set(review.questions.map(\.row))
            return review.rows.filter { !asked.contains($0.key) }
        }

        private func row(_ row: ReviewRow) -> some View {
            FoundTuneRow(shown: review.shownTune(row), review: review, focusedCheck: $focusedCheck)
                .equatable()
        }
    }
#endif
