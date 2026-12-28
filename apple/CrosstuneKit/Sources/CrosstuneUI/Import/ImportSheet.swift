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
    @Environment(\.dismiss) private var dismiss
    @Environment(AccountSession.self) private var session: AccountSession?
    @State private var model: ImportModel?

    public init(entry: ImportEntry) {
        self.entry = entry
    }

    /// No taller than the Settings window it can open over; the form scrolls.
    static let macSize = MacSheetSize(minHeight: 440, idealHeight: 480)

    public var body: some View {
        #if os(macOS)
            Group {
                if let model {
                    ImportContent(model: model)
                } else {
                    // Loading is silence, but Cancel stays a way out should no store ever arrive.
                    MacSheet(
                        title: ImportCopy.title, size: Self.macSize,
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
        let model = ImportModel(
            store: store, analytics: analytics, entry: entry,
            isOffline: { [session] in session?.isOffline ?? true },
            hasImportService: { [session] in session?.importService != nil })
        self.model = model
        model.reportOpening()
    }

    #if os(iOS)
        private var phoneBody: some View {
            NavigationStack {
                Group {
                    if let model {
                        ImportContent(model: model)
                    } else {
                        // Loading is silence, but Cancel stays a way out should no store ever arrive.
                        Color.clear
                            .navigationTitle(ImportCopy.title)
                            .toolbar {
                                ToolbarItem(placement: .cancellationAction) {
                                    Button(TuneFormSheet.cancel) { dismiss() }
                                }
                            }
                    }
                }
                .navigationBarTitleDisplayMode(.inline)
            }
            .task(makeModel)
            .shellSheet()
        }
    #endif
}

private struct ImportContent: View {
    let model: ImportModel

    @State private var isPickingFile = false
    @State private var returnKey = HeldReturnKey()

    #if os(macOS)
        var body: some View {
            MacSheet(
                title: model.page.title, subtitle: model.page == .source ? ImportCopy.sourceIntro : nil,
                size: ImportSheet.macSize, cancel: macCancel, primary: macPrimary
            ) {
                if model.page == .source {
                    ImportHelp(label: ImportCopy.helpWithImporting, destination: ImportCopy.helpURL)
                }
            } content: {
                ImportPageContent(model: model, returnKey: returnKey, pickFile: pickFile)
            }
            .modifier(DiscardQuestion(model: model, returnKey: returnKey))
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
            case .paste:
                .init(ImportCopy.continueAction, isEnabled: model.canContinue) {
                    Task { await model.continueFromPaste() }
                }
            case .review:
                .init(model.addLabel, isEnabled: model.canAdd) {
                    let isRepeat = returnKey.isRepeating
                    // The sheet shows the failure.
                    Task { try? await model.add(isRepeat: isRepeat) }
                }
            case .done:
                .init(ImportCopy.importAnotherList, isEnabled: model.isMainButtonReady) {
                    model.importAnotherList(isRepeat: returnKey.isRepeating)
                }
            default: nil
            }
        }
    #else
        var body: some View {
            ImportPageContent(model: model, returnKey: returnKey, pickFile: pickFile)
                .navigationTitle(model.page.title)
                .toolbar {
                    if !isDone {
                        ToolbarItem(placement: .cancellationAction) {
                            Group {
                                if model.canGoBack {
                                    Button(ImportCopy.back, systemImage: "chevron.backward", action: model.back)
                                        .disabled(model.isAdding)
                                } else {
                                    Button(TuneFormSheet.cancel, action: model.requestClose)
                                }
                            }
                            .modifier(DiscardQuestion(model: model, returnKey: returnKey))
                        }
                    }
                    if model.page == .paste || model.page == .review {
                        ConfirmToolbarItem {
                            if model.page == .paste {
                                AsyncButton(closesOnSuccess: true, action: model.continueFromPaste) {
                                    Text(ImportCopy.continueAction)
                                }
                                .disabled(!model.hasTextToReview)
                            } else {
                                AsyncButton(closesOnSuccess: true) {
                                    try await model.add(isRepeat: returnKey.isRepeating)
                                } label: {
                                    Text(model.addLabel)
                                }
                                .disabled(!model.hasTunesToAdd)
                            }
                        }
                    }
                }
                .modifier(ImportLifecycle(model: model, returnKey: returnKey, isPickingFile: $isPickingFile))
        }

        private var isDone: Bool {
            if case .done = model.page { true } else { false }
        }
    #endif

    private func pickFile() { isPickingFile = true }
}

/// The page that shows, under the reason that the last try failed.
private struct ImportPageContent: View {
    let model: ImportModel
    let returnKey: HeldReturnKey
    let pickFile: () -> Void

    var body: some View {
        page
            .safeAreaInset(edge: .top, spacing: 0) {
                if let failure = model.failure {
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
            case .source, .paste, .review: Palette.groupedBackground
            default: Palette.pageBackground
            }
        #else
            Palette.pageBackground
        #endif
    }

    @ViewBuilder private var page: some View {
        switch model.page {
        case .source: ImportSourcePage(model: model)
        case .paste: PastePage(model: model, pickFile: pickFile)
        case .review:
            if let review = model.review {
                ReviewPage(review: review)
            }
        case .done(let added):
            DonePage(added: added, close: model.requestClose) {
                model.importAnotherList(isRepeat: returnKey.isRepeating)
            }
        case .permission, .photos, .link, .sheets, .file, .tab, .columns, .reading:
            // Keeps the page filled, so its title and a drop still have a place.
            Color.clear
        }
    }
}

/// Asks before the import is lost.
private struct DiscardQuestion: ViewModifier {
    @Bindable var model: ImportModel
    let returnKey: HeldReturnKey

    func body(content: Content) -> some View {
        content
            .confirmationDialog(
                ImportCopy.discardTitle, isPresented: $model.confirmsDiscard, titleVisibility: .visible
            ) {
                Button(RecordSheetModel.discard, role: .destructive) {
                    model.discard(isRepeat: returnKey.isRepeating)
                }
            } message: {
                Text(ImportCopy.discardMessage)
            }
    }
}

/// What the import sheet does around its pages on every platform: the wait before the main button
/// takes a press, dropped files, closing, and the file picker.
private struct ImportLifecycle: ViewModifier {
    let model: ImportModel
    let returnKey: HeldReturnKey
    @Binding var isPickingFile: Bool

    @Environment(\.dismiss) private var dismiss
    #if os(macOS)
        @State private var isDropTargeted = false
    #endif

    func body(content: Content) -> some View {
        content
            .task(id: model.mainButtonWait) {
                let wait = model.mainButtonWait
                do {
                    try await Task.sleep(for: Self.mainButtonDelay)
                } catch {
                    return
                }
                model.readyMainButton(after: wait)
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
                // A swipe that is refused asks what Cancel asks.
                .background { RefusedDismissalWatch(onRefusal: model.requestClose) }
            #endif
            .interactiveDismissDisabled(model.hasSomethingToLose || model.isAdding)
            .onChange(of: model.isClosed) { dismiss() }
            .coversShell(isPickingFile)
            .fileImporter(
                isPresented: $isPickingFile, allowedContentTypes: [.plainText], allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls): model.openFiles(urls)
                case .failure(let error): model.report(error)
                }
            }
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
