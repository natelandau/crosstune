import CrosstuneAnalytics
import CrosstuneCommands
import CrosstuneDesign
import SwiftUI
import UniformTypeIdentifiers

#if os(iOS)
    import PhotosUI
    import VisionKit
#endif

/// A way to add scans.
public enum ScanAddChoice: String, Hashable, Sendable, Identifiable {
    case scan
    case photo
    case file

    public static let scanLabel = "Scan"
    public static let photoLabel = "Choose Photo"
    public static let fileLabel = "Choose File"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .scan: Self.scanLabel
        case .photo: Self.photoLabel
        case .file: Self.fileLabel
        }
    }

    public var systemImage: String {
        switch self {
        case .scan: "doc.viewfinder"
        case .photo: "photo.on.rectangle"
        case .file: "folder"
        }
    }

    /// The choices a device offers: Scan only where the document camera runs, which leaves out
    /// the simulator; Choose Photo only with a photo library; Choose File everywhere.
    static func available(scanSupported: Bool, photoLibrary: Bool) -> [ScanAddChoice] {
        (scanSupported ? [.scan] : []) + (photoLibrary ? [.photo] : []) + [.file]
    }

    /// The choices this device offers. The Mac has neither the document camera nor the photo
    /// picker, so it offers Choose File alone.
    @MainActor static var onThisDevice: [ScanAddChoice] {
        #if os(iOS)
            available(scanSupported: VNDocumentCameraViewController.isSupported, photoLibrary: true)
        #else
            available(scanSupported: false, photoLibrary: false)
        #endif
    }
}

/// A control that adds scans: a menu of the ways this device adds them, or a plain button
/// where there is only one. The caller styles it: the Scans heading's "+", or a dashed Add Scan
/// with `labelMenuAppearance(ring: .surface)`.
struct ScanAddMenu<Label: View>: View {
    let isEnabled: Bool
    @Binding var choice: ScanAddChoice?
    @ViewBuilder let label: Label

    var body: some View {
        let choices = ScanAddChoice.onThisDevice
        Group {
            if choices.count == 1, let only = choices.first {
                Button {
                    choice = only
                } label: {
                    label
                }
            } else {
                Menu {
                    ScanAddChoices(choices: choices, choice: $choice)
                } label: {
                    label
                }
            }
        }
        .disabled(!isEnabled)
    }
}

/// One item per way to add scans.
private struct ScanAddChoices: View {
    let choices: [ScanAddChoice]
    @Binding var choice: ScanAddChoice?

    var body: some View {
        ForEach(choices) { option in
            Button(option.label, systemImage: option.systemImage) { choice = option }
        }
    }
}

extension ScanAddMenu where Label == ScanAddGlyph {
    /// The Scans header's add control, a glyph.
    init(isEnabled: Bool, choice: Binding<ScanAddChoice?>) {
        self.init(isEnabled: isEnabled, choice: choice) { ScanAddGlyph() }
    }
}

/// Glyph only, on the label itself, since on the menu the style would reach its items too.
struct ScanAddGlyph: View {
    var body: some View {
        Label(ScanCopy.addScans, systemImage: "plus")
            .labelStyle(.iconOnly)
    }
}

/// Presents the picker or scanner the add menu chose and hands what it returns to `onPick`, each
/// image named for a message that says it could not be read.
struct ScanImport: ViewModifier {
    @Binding var choice: ScanAddChoice?
    let onPick: @MainActor ([ScanPick], ScanVia) -> Void
    let onFailure: @MainActor (any Error) -> Void

    #if os(iOS)
        @State private var photos: [PhotosPickerItem] = []
    #endif

    func body(content: Content) -> some View {
        content
            .coversShell(choice == .file)
            .fileImporter(isPresented: shows(.file), allowedContentTypes: [.image], allowsMultipleSelection: true) {
                result in
                switch result {
                case .success(let urls): onPick(urls.map(ScanPick.file), .file)
                case .failure(let error): onFailure(error)
                }
            }
            #if os(iOS)
                .coversShell(choice == .photo)
                .photosPicker(isPresented: shows(.photo), selection: $photos, maxSelectionCount: nil, matching: .images)
                .onChange(of: photos) { _, picked in
                    guard !picked.isEmpty else { return }
                    photos = []
                    onPick(
                        picked.enumerated().map { offset, item in
                            ScanPick.data(name: ScanImport.photoName(offset)) {
                                guard let data = try await item.loadTransferable(type: Data.self) else {
                                    throw PreparedScan.Error.undecodable
                                }
                                return data
                            }
                        }, .photoLibrary)
                }
                .fullScreenCover(isPresented: shows(.scan)) {
                    ScanSheet(onFinish: { pages in
                        onPick(
                            (0..<pages.count).compactMap(pages.image).enumerated().map { offset, image in
                                let scanned = ScannedImage(image: image)
                                return ScanPick(name: ScanImport.scannedPageName(offset)) {
                                    try PreparedScan.make(from: scanned.image)
                                }
                            }, .documentScanner)
                    })
                }
            #endif
    }

    /// A photo has no file name to quote, so it is named by its place in the pick.
    nonisolated static func photoName(_ offset: Int) -> String { "Photo \(offset + 1)" }
    nonisolated static func scannedPageName(_ offset: Int) -> String { "Scanned page \(offset + 1)" }

    private func shows(_ option: ScanAddChoice) -> Binding<Bool> {
        Binding {
            choice == option
        } set: { shown in
            if !shown && choice == option { choice = nil }
        }
    }
}

#if os(iOS)
    /// A scanned page carried to the background task that prepares it. A `CGImage` is immutable
    /// once made, so handing it across is safe.
    private struct ScannedImage: @unchecked Sendable {
        let image: CGImage
    }
#endif
