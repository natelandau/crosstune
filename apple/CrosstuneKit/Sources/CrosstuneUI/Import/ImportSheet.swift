import CrosstuneAnalytics
import CrosstuneAuth
import CrosstuneDesign
import CrosstuneStore
import SwiftUI
import UniformTypeIdentifiers

#if os(macOS)
    import AppKit
#endif

/// Imports tunes: choose where they come from, check one row per tune, then add the checked rows
/// in one write.
///
/// Reads the store, the analytics, and the account from the environment.
public struct ImportSheet: View {
    private let entry: ImportEntry

    @Environment(\.store) private var store
    @Environment(\.analytics) private var analytics
    @Environment(\.googleClientID) private var googleClientID
    @Environment(\.dismiss) private var dismiss
    @Environment(AccountSession.self) private var session: AccountSession?
    @State private var model: ImportModel?
    #if os(macOS)
        /// Set once, as every page of the sheet has one size and the person can drag its edges.
        @State private var macSize: MacSheetSize
    #endif

    public init(entry: ImportEntry) {
        self.entry = entry
        #if os(macOS)
            _macSize = State(initialValue: .importing(from: entry, over: NSApp?.keyWindow))
        #endif
    }

    public var body: some View {
        #if os(macOS)
            Group {
                if let model {
                    ImportContent(model: model, size: macSize)
                } else {
                    // Loading is silence, but Cancel stays a way out should no store ever arrive.
                    MacSheet(
                        title: ImportCopy.title, size: macSize,
                        cancel: .cancel(TuneFormSheet.cancel) { dismiss() }, primary: nil
                    ) {
                        Color.clear
                    }
                }
            }
            .task(makeModel)
            .shellSheet()
        #else
            phoneBody
        #endif
    }

    private func makeModel() async {
        guard model == nil, let store else { return }
        // The account can change while the sheet is open, and this sheet's catalog, answer about AI, and
        // photos belong to the one it opened for.
        let isAccountOpen: @MainActor () -> Bool = { [session, store] in session?.store?.userID == store.userID }
        let syncAnswers: @Sendable () async -> Bool = { [session] in
            guard let engine = await session?.syncEngine else { return false }
            return await engine.pullFromNow()
        }
        let model = ImportModel(
            store: store, analytics: analytics, entry: entry, googleClientID: googleClientID,
            isOffline: { [session] in session?.isOffline ?? true }, isAccountOpen: isAccountOpen,
            syncAnswers: store.isDevice ? nil : syncAnswers,
            importService: { [session] in isAccountOpen() ? session?.importService : nil })
        self.model = model
        model.didOpen()
    }

    #if os(iOS)
        private var phoneBody: some View {
            Group {
                if let model {
                    ImportContent(model: model)
                } else {
                    NavigationStack {
                        // Loading is silence, but Cancel stays a way out should no store ever arrive.
                        Color.clear
                            .navigationTitle(ImportCopy.title)
                            .navigationBarTitleDisplayMode(.inline)
                            .toolbar {
                                ToolbarItem(placement: .cancellationAction) {
                                    Button(TuneFormSheet.cancel) { dismiss() }
                                }
                            }
                    }
                }
            }
            .task(makeModel)
            // A regular window's form is too narrow for the columns of a table.
            .shellSheet(regularSize: .page)
        }
    #endif
}

/// The pages of the import, once the sheet has a store.
struct ImportContent: View {
    let model: ImportModel

    @State private var isPickingFile = false
    @State private var returnKey = HeldReturnKey()

    #if os(macOS)
        let size: MacSheetSize

        @State private var isSettingForAll = false

        var body: some View {
            MacSheet(
                title: model.page.title, subtitle: model.page == .source ? ImportCopy.sourceIntro : nil,
                size: size, cancel: macCancel, primary: macPrimary,
                openingFocus: model.page.opensInField ? .firstField : .anchor
            ) {
                if model.page == .source {
                    ImportHelp(label: ImportCopy.helpWithImporting, destination: ImportCopy.helpURL)
                } else if case .permission = model.page {
                    Button(ImportCopy.notNow, action: model.declineAI)
                        .buttonStyle(.text)
                        .disabled(!model.canDeclineAI)
                } else if model.page == .review, let review = model.review {
                    if !review.rows.isEmpty {
                        Button(ImportCopy.setForAllMenu) { isSettingForAll = true }
                            .buttonStyle(.tinted)
                            .popover(isPresented: $isSettingForAll) { SetForAllPage(review: review) }
                    }
                    if model.leftToChoose > 0 {
                        Text(ImportCopy.leftToChoose(model.leftToChoose))
                            .font(MacStyle.secondary)
                            .foregroundStyle(Palette.textSecondary)
                    }
                }
            } content: {
                ImportPageContent(model: model, returnKey: returnKey, pickFile: pickFile)
            }
            .modifier(ImportLifecycle(model: model, returnKey: returnKey, isPickingFile: $isPickingFile))
        }

        /// Back sits where Cancel does, so Escape goes back one page and then asks to close.
        private var macCancel: MacSheetAction {
            if case .done = model.page { return .cancel(RecordSheetModel.done, action: model.requestClose) }
            return model.canGoBack
                ? .cancel(ImportCopy.back, isEnabled: !model.isAdding, action: model.back)
                : .cancel(TuneFormSheet.cancel, action: model.requestClose)
        }

        private var macPrimary: MacSheetAction? {
            switch model.page {
            case _ where model.showsContinue:
                mainButton(ImportCopy.continueAction, isEnabled: model.canContinue) { isStrayPress in
                    await model.continueToNextPage(isStrayPress: isStrayPress)
                }
            case .review:
                mainButton(model.addLabel, isEnabled: model.canAdd) { isStrayPress in
                    // The sheet shows the failure.
                    try? await model.add(isStrayPress: isStrayPress)
                }
            case .permission:
                mainButton(
                    ImportCopy.allowAndContinue, isEnabled: model.isMainButtonReady && !model.isReading
                ) { isStrayPress in
                    await model.allowAI(isStrayPress: isStrayPress)
                }
            case .done:
                mainButton(ImportCopy.importAnotherList, isEnabled: model.isMainButtonReady) { isStrayPress in
                    model.importAnotherList(isStrayPress: isStrayPress)
                }
            default: nil
            }
        }

        /// The button that Return presses. `press` gets whether the press was not meant for it.
        private func mainButton(
            _ label: String, isEnabled: Bool, press: @escaping @MainActor (_ isStrayPress: Bool) async -> Void
        ) -> MacSheetAction {
            .init(label, isEnabled: isEnabled) {
                // Only the press itself can tell, so this comes before any wait.
                let isStrayPress = returnKey.isStrayPress(on: model.page)
                Task { await press(isStrayPress) }
            }
        }
    #else
        var body: some View {
            NavigationStack(path: detailPath) {
                root
                    .navigationBarTitleDisplayMode(.inline)
                    .navigationDestination(for: ImportPage.self) { page in
                        if let review = model.review {
                            ReviewDetailPage(page: page, review: review, model: model)
                        }
                    }
            }
            .modifier(ImportLifecycle(model: model, returnKey: returnKey, isPickingFile: $isPickingFile))
        }

        /// The review's detail page while one is open. The model holds which page shows, and the
        /// review stays in place under it.
        private var detailPath: Binding<[ImportPage]> {
            Binding {
                model.page.isReviewDetail ? [model.page] : []
            } set: { path in
                if let page = path.last { model.openReviewDetail(page) } else { model.closeReviewDetail() }
            }
        }

        /// The page that a detail page covers, or the one that shows.
        private var rootPage: ImportPage { model.page.isReviewDetail ? .review : model.page }

        private var root: some View {
            ImportPageContent(model: model, returnKey: returnKey, pickFile: pickFile)
                .navigationTitle(rootPage.title)
                .toolbar {
                    if !isDone {
                        ToolbarItem(placement: .cancellationAction) {
                            if model.canGoBack {
                                Button(ImportCopy.back, systemImage: "chevron.backward", action: model.back)
                                    .disabled(model.isAdding)
                            } else {
                                Button(TuneFormSheet.cancel, action: model.requestClose)
                            }
                        }
                    }
                    if model.showsContinue || rootPage == .review {
                        ConfirmToolbarItem {
                            if model.showsContinue {
                                AsyncButton(closesOnSuccess: true) {
                                    await model.continueToNextPage(isStrayPress: returnKey.isStrayPress)
                                } label: {
                                    Text(ImportCopy.continueAction)
                                }
                                // A new page is a new button, with no spinner or check of the last one.
                                .id(rootPage)
                                .disabled(!model.isReadyToContinue)
                            } else {
                                AsyncButton(closesOnSuccess: true) {
                                    try await model.add(isStrayPress: returnKey.isStrayPress)
                                } label: {
                                    Text(model.addLabel)
                                }
                                .disabled(!model.hasTunesToAdd)
                            }
                        }
                    }
                }
        }

        private var isDone: Bool {
            if case .done = model.page { true } else { false }
        }
    #endif

    private func pickFile() { isPickingFile = true }
}

/// Puts the reason that the last try failed over a page.
struct ShowsImportFailure: ViewModifier {
    let model: ImportModel

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .top, spacing: 0) {
                if let failure = model.failureOverPage {
                    FailureText(failure)
                        .contentMask()
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        #if os(macOS)
                            .padding(.horizontal, MacStyle.sheetMargin)
                        #else
                            .padding(.horizontal, 32)
                            .padding(.top, 8)
                        #endif
                        .padding(.bottom, 12)
                        // The page scrolls under it.
                        .background(pageColor)
                }
            }
    }

    /// The color that the page itself draws behind its content.
    private var pageColor: Color {
        #if os(iOS)
            switch model.page {
            case .permission, .done: Palette.pageBackground
            default: Palette.groupedBackground
            }
        #else
            Palette.pageBackground
        #endif
    }
}

/// The page that shows, under the reason that the last try failed.
private struct ImportPageContent: View {
    let model: ImportModel
    let returnKey: HeldReturnKey
    let pickFile: () -> Void

    var body: some View {
        page.modifier(ShowsImportFailure(model: model))
    }

    @ViewBuilder private var page: some View {
        switch model.page {
        case .source: ImportSourcePage(model: model)
        case .paste: PastePage(model: model)
        case .file: FilePage(model: model, pickFile: pickFile)
        case .tab: TabPage(model: model)
        case .columns: ColumnsPage(model: model)
        case .review, .editTune, .setForAll:
            if let review = model.review {
                ReviewPage(review: review, model: model)
            }
        case .done(let added, let merged):
            DonePage(added: added, merged: merged, close: model.requestClose) {
                model.importAnotherList(isStrayPress: returnKey.isStrayPress)
            }
        case .reading: ReadingPage(model: model)
        case .permission(let permission):
            PermissionPage(permission: permission, model: model, returnKey: returnKey)
        case .photos: PhotosPage(model: model)
        case .link: PlaylistPage(model: model, returnKey: returnKey)
        case .sheets: SheetsPage(model: model, returnKey: returnKey)
        }
    }
}

/// Asks before the import is lost, whatever page shows.
///
/// Put it on the whole sheet. A page or a button that goes away takes its dialog with it, and the
/// model would wait for an answer that nobody can give.
private struct DiscardQuestion: ViewModifier {
    @Bindable var model: ImportModel
    let returnKey: HeldReturnKey

    func body(content: Content) -> some View {
        #if os(macOS)
            content
                .coversShell(model.confirmsDiscard)
                .confirmationDialog(
                    ImportCopy.discardTitle, isPresented: $model.confirmsDiscard, titleVisibility: .visible
                ) {
                    discardButton
                } message: {
                    Text(ImportCopy.discardMessage)
                }
        #else
            content
                .coversShell(model.confirmsDiscard)
                .alert(ImportCopy.discardTitle, isPresented: $model.confirmsDiscard) {
                    discardButton
                    Button(TuneFormSheet.cancel, role: .cancel) {}
                } message: {
                    Text(ImportCopy.discardMessage)
                }
        #endif
    }

    private var discardButton: some View {
        Button(RecordSheetModel.discard, role: .destructive) {
            model.discard(isStrayPress: returnKey.isStrayPress)
        }
    }
}

extension ImportPage {
    /// Whether a screen reader must be told that this page took the place of another. The pages of
    /// the sheet replace each other in place, and one can open with no press, once a read ends.
    fileprivate func needsAnnouncement(after before: ImportPage) -> Bool {
        // The system tells of a page that it pushes over the review, and of its close.
        if isReviewDetail || before.isReviewDetail { return false }
        return switch self {
        // Two pages put the focus in their text, and the last page says its result.
        case .paste, .link, .done: false
        default: true
        }
    }
}

/// What the import sheet does around its pages on every platform: the wait before the main button
/// takes a press, changes of the catalog, spoken failures, dropped files, closing, the question
/// before the import is lost, and the file picker.
private struct ImportLifecycle: ViewModifier {
    let model: ImportModel
    let returnKey: HeldReturnKey
    @Binding var isPickingFile: Bool

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.premium) private var premium
    @Environment(\.plan) private var plan
    #if os(macOS)
        @State private var isDropTargeted = false
        private let hasRoomForColumns = true
    #else
        @Environment(\.windowIsRegular) private var hasRoomForColumns
    #endif

    init(model: ImportModel, returnKey: HeldReturnKey, isPickingFile: Binding<Bool>) {
        self.model = model
        self.returnKey = returnKey
        _isPickingFile = isPickingFile
    }

    func body(content: Content) -> some View {
        content
            .modifier(DiscardQuestion(model: model, returnKey: returnKey))
            .onDisappear(perform: sheetDidClose)
            // The account can still load as the sheet opens.
            .task(id: model.importService() != nil) { await model.loadAllowance() }
            .onChange(of: plan?.plan.kind, initial: true) { _, kind in
                model.planDidChange(isPremium: kind.flatMap { $0 == .unknown ? nil : $0 == .premium })
            }
            // The person can come back from buying Premium.
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { model.askOnceMoreForPremium() }
            }
            .task(id: hasRoomForColumns) { await model.setShowsColumnsOnReview(hasRoomForColumns) }
            .task(id: model.mainButtonWait) {
                let wait = model.mainButtonWait
                do {
                    try await Task.sleep(for: Self.mainButtonDelay)
                } catch {
                    return
                }
                model.readyMainButton(after: wait)
            }
            .task(id: model.review?.followID) { await model.review?.followStore() }
            .onChange(of: model.page) { before, page in
                guard page.needsAnnouncement(after: before) else { return }
                // The new page is on screen only after this update.
                Task {
                    #if os(macOS)
                        AccessibilityNotification.Announcement(page.title).post()
                    #else
                        AccessibilityNotification.ScreenChanged(nil).post()
                    #endif
                }
            }
            .onChange(of: model.failureCount) {
                if let failure = model.failure { AccessibilityNotification.Announcement(failure).post() }
            }
            .dropDestination(for: URL.self) { urls, _ in
                // A link dragged from a browser arrives as a URL too, and has no file to open.
                let files = urls.filter(\.isFileURL)
                guard model.canOpenFiles, !files.isEmpty else { return false }
                model.openFiles(files)
                return true
            } isTargeted: { isTargeted in
                #if os(macOS)
                    isDropTargeted = isTargeted
                #endif
            }
            #if os(macOS)
                .overlay {
                    if isDropTargeted { DropOverlay() }
                }
            #endif
            #if os(iOS)
                .task(id: model.mainButtonWait) { await returnKey.follow(for: Self.mainButtonDelay) }
                .endsHeldReturnOnTouch(returnKey)
                .onChange(of: scenePhase) { _, phase in
                    if phase != .active { returnKey.endHold() }
                }
                // A swipe that is refused asks what Cancel asks.
                .background { RefusedDismissalWatch(onRefusal: model.requestClose) }
            #endif
            // A sheet that can be covered does not take its disappearance for a close, so a swipe must
            // close it as Cancel does.
            .interactiveDismissDisabled(model.asksBeforeClosing || model.isAdding || model.canBeCovered)
            // The Settings window on the Mac keeps its sheets when the account changes.
            .onChange(of: model.isAccountOpen()) { model.closeIfAccountClosed() }
            .onChange(of: model.isClosed) { dismiss() }
            .coversShell(isPickingFile)
            .fileImporter(
                isPresented: $isPickingFile, allowedContentTypes: ImportFile.contentTypes,
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls): model.openFiles(urls)
                case .failure(let error): model.filePickerFailed(error)
                }
            }
            .modifier(PhotoPickers(model: model))
    }

    private func sheetDidClose() {
        #if os(macOS)
            // Google's page has a window of its own, and there is no camera.
            model.sheetDidClose(platformCoversSheets: false)
        #else
            model.sheetDidClose(platformCoversSheets: true)
        #endif
        // The plans can only show once this sheet is gone.
        if model.opensPlanAfterClose { premium?.present(.aiReads, for: .viewPlan) }
    }

    /// How long the main button waits: the second press of a double click or double tap aimed at
    /// the page before lands within it.
    private static var mainButtonDelay: Duration {
        #if os(macOS)
            .seconds(NSEvent.doubleClickInterval)
        #else
            .milliseconds(350)
        #endif
    }
}
