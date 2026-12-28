import CrosstuneCommands
import CrosstuneDesign
import SwiftUI

/// What a screen reader goes to after Try Again, whose button goes away with the press.
private enum FocusedStatus: Hashable {
    case progress
    case problem(PhotoPage.ID)
}

/// Shows AI reading the photos: the page that is read, the tunes that were found so far, and each
/// page that gave none.
struct PhotoReadingPage: View {
    let model: ImportModel

    /// The page of the last Try Again, until its new read ends.
    @State private var retriedPage: PhotoPage.ID?
    @AccessibilityFocusState private var focusedStatus: FocusedStatus?

    private var photos: PhotoPages { model.photos }

    /// Why the page gave no tunes. A page that Back kept from being sent counts as one that was not
    /// read, unless the note says why it waits.
    private func problem(of page: PhotoPage) -> String? {
        if page.isWaiting, !photos.isReading, model.photoReadingNote == nil { return ImportCopy.pageFailed }
        return page.problem
    }

    private func retry(_ page: PhotoPage) {
        retriedPage = page.id
        model.retryPage(page.id)
        focus(.progress)
    }

    /// The row is on screen only after this update.
    private func focus(_ status: FocusedStatus) {
        Task { focusedStatus = status }
    }

    var body: some View {
        ImportForm {
            if let note = model.photoReadingNote {
                #if os(macOS)
                    ImportNote(text: note, model: model)
                #else
                    Section {
                        ImportNote(text: note, model: model)
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                    }
                #endif
            }
            if photos.isReading {
                ReviewSection {
                    PhotoReadingProgress(photos: photos, focusedStatus: $focusedStatus)
                }
            }
            ForEach(photos.pages.enumerated(), id: \.element.id) { index, page in
                if let problem = problem(of: page) {
                    ReviewSection(ImportCopy.page(index + 1)) {
                        PhotoProblem(
                            page: page, number: index + 1, problem: problem, focusedStatus: $focusedStatus
                        ) {
                            retry(page)
                        }
                    }
                }
            }
            if !photos.tunes.isEmpty {
                ReviewSection(photos.isReading ? nil : ImportCopy.tunesHeader(photos.tunes.count)) {
                    ForEach(photos.tunes.enumerated(), id: \.offset) { _, tune in
                        ReadTuneRow(tune: tune)
                    }
                }
            }
        }
        .onChange(of: photos.isReading) { _, isReading in
            // The review opens by itself when nothing went wrong.
            guard !isReading else { return }
            let retried = photos.pages.first { $0.id == retriedPage }
            retriedPage = nil
            // The focus reads the problem out.
            if let retried, retried.problem != nil { return focus(.problem(retried.id)) }
            guard let problem = model.photoReadingNote ?? photos.pages.lazy.compactMap(\.problem).first
            else { return }
            AccessibilityNotification.Announcement(problem).post()
        }
    }
}

extension PhotoPage {
    /// Why the page gave no tunes, once that is known.
    fileprivate var problem: String? {
        if hasFailed { return ImportCopy.pageFailed }
        return tunes?.isEmpty == true ? ImportCopy.noTunesOnPage : nil
    }
}

/// The page that is read now, and how many of all pages are done.
private struct PhotoReadingProgress: View {
    let photos: PhotoPages
    let focusedStatus: AccessibilityFocusState<FocusedStatus?>.Binding

    @ScaledMetric private var photoHeight: CGFloat = 200

    var body: some View {
        let index = photos.pages.firstIndex(where: \.isSending) ?? photos.pages.firstIndex(where: \.isWaiting) ?? 0
        let total = photos.pages.count
        VStack(alignment: .leading, spacing: 12) {
            if photos.pages.indices.contains(index) {
                PhotoPreview(page: photos.pages[index])
                    .frame(width: photoHeight * 3 / 4, height: photoHeight)
                    .frame(maxWidth: .infinity)
            }
            HStack(alignment: .firstTextBaseline) {
                Text(ImportCopy.readingPage(index + 1, of: total))
                    .font(PageStyle.body.weight(.semibold))
                    .foregroundStyle(.textPrimary)
                Spacer(minLength: 12)
                if !photos.tunes.isEmpty {
                    Text(CatalogSearch.tunes(photos.tunes.count))
                        .font(PageStyle.secondary)
                        .foregroundStyle(.textSecondary)
                        .monospacedDigit()
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityFocused(focusedStatus, equals: .progress)
            CountedProgressView(
                text: nil,
                progress: CountedProgress(done: photos.pages.count { !$0.isWaiting && !$0.isSending }, total: total)
            )
            .accessibilityLabel(ImportCopy.readingYourList)
        }
        .padding(.vertical, 4)
    }
}

/// A page with no tunes, and the way to read it again when it failed.
private struct PhotoProblem: View {
    let page: PhotoPage
    let number: Int
    let problem: String
    let focusedStatus: AccessibilityFocusState<FocusedStatus?>.Binding
    let retry: () -> Void

    @ScaledMetric private var photoWidth: CGFloat = 60

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            PhotoPreview(page: page)
                .frame(width: photoWidth, height: photoWidth * 4 / 3)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                Text(problem)
                    .font(PageStyle.body)
                    .foregroundStyle(.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityFocused(focusedStatus, equals: .problem(page.id))
                if !page.isRead {
                    Button(ImportCopy.tryAgain, action: retry)
                        .buttonStyle(.tinted)
                        .accessibilityLabel(ImportCopy.tryAgain(page: number))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 4)
    }
}

/// A tune that was read, before the person can change it.
private struct ReadTuneRow: View {
    let tune: FoundTune

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(tune.title)
                .contentMask()
                .foregroundStyle(.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let key = KeyModeText.row(key: tune.key, modes: tune.modes) {
                Text(key.text)
                    .contentMask()
                    .foregroundStyle(.textSecondary)
                    .accessibilityLabel(key.spoken ?? key.text)
            }
        }
        .font(PageStyle.body)
        .accessibilityElement(children: .combine)
    }
}
