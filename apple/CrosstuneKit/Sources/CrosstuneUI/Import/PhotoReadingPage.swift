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

    /// The pages that Back kept from being sent. A note says why other pages wait.
    private var hasUnsentPages: Bool {
        !photos.isReading && model.photoReadingNote == nil && photos.pages.contains(where: \.isWaiting)
    }

    /// Each page that gave no tunes, with its number.
    private var pagesWithProblem: [(number: Int, page: PhotoPage, problem: String)] {
        photos.pages.enumerated().compactMap { index, page in page.problem.map { (index + 1, page, $0) } }
    }

    private var waitingPages: [(number: Int, page: PhotoPage)] {
        photos.pages.enumerated().filter(\.element.isWaiting).map { ($0.offset + 1, $0.element) }
    }

    private var readTunes: [ReadTune] {
        photos.pages.flatMap { page in
            (page.tunes ?? []).enumerated().map { place, tune in
                ReadTune(id: .init(page: page.id, place: place), tune: tune)
            }
        }
    }

    private func sendWaitingPhotos() {
        model.sendWaitingPhotos()
        focus(.progress)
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
                ImportNoteSection(ImportNote(text: note, model: model))
            }
            if photos.isReading {
                ReviewSection {
                    PhotoReadingProgress(photos: photos, focusedStatus: $focusedStatus)
                }
            }
            ForEach(pagesWithProblem, id: \.page.id) { number, page, problem in
                ReviewSection(ImportCopy.page(number)) {
                    PhotoProblem(page: page, number: number, problem: problem, focusedStatus: $focusedStatus) {
                        retry(page)
                    }
                }
            }
            if hasUnsentPages {
                ReviewSection {
                    ForEach(waitingPages, id: \.page.id) { number, page in
                        HStack(alignment: .top, spacing: 12) {
                            PhotoThumbnail(page: page)
                            Text(ImportCopy.page(number))
                                .font(PageStyle.body)
                                .foregroundStyle(.textPrimary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.vertical, 4)
                    }
                    Button(ImportCopy.tryAgain, action: sendWaitingPhotos)
                        .buttonStyle(.tinted)
                }
            }
            let tunes = readTunes
            if !tunes.isEmpty {
                ReviewSection(photos.isReading ? nil : ImportCopy.tunesHeader(tunes.count)) {
                    ForEach(tunes) { ReadTuneRow(tune: $0.tune) }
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
    var problem: String? {
        switch reading {
        case .waiting, .sending: nil
        case .failed(let hasNoResponse): hasNoResponse ? ImportCopy.pageNoConnection : ImportCopy.pageFailed
        case .read(let tunes): tunes.isEmpty ? ImportCopy.noTunesOnPage : nil
        }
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
        let tuneCount = photos.pages.reduce(0) { $0 + ($1.tunes?.count ?? 0) }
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
                if tuneCount > 0 {
                    Text(CatalogSearch.tunes(tuneCount))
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

/// The photo of a page, in the row that names it.
private struct PhotoThumbnail: View {
    let page: PhotoPage

    @ScaledMetric private var width: CGFloat = 60

    var body: some View {
        PhotoPreview(page: page)
            .frame(width: width, height: width * 4 / 3)
            .accessibilityHidden(true)
    }
}

/// A page with no tunes, and the way to read it again when it failed.
private struct PhotoProblem: View {
    let page: PhotoPage
    let number: Int
    let problem: String
    let focusedStatus: AccessibilityFocusState<FocusedStatus?>.Binding
    let retry: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            PhotoThumbnail(page: page)
            VStack(alignment: .leading, spacing: 8) {
                Text(problem)
                    .font(PageStyle.body)
                    .foregroundStyle(.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityFocused(focusedStatus, equals: .problem(page.id))
                if page.hasFailed {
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

/// A tune of one page. Its ID stays the same when an earlier page gives its tunes later.
private struct ReadTune: Identifiable {
    struct ID: Hashable {
        let page: PhotoPage.ID
        /// Which tune of the page it is.
        let place: Int
    }

    let id: ID
    let tune: FoundTune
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
