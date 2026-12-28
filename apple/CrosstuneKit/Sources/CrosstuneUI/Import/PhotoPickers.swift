import CrosstuneCommands
import PhotosUI
import SwiftUI

#if os(iOS)
    import VisionKit
#endif

extension PhotoPicker {
    /// Whether this device has the document camera, which the Mac and the simulators do not.
    @MainActor static var hasCamera: Bool {
        #if os(iOS)
            VNDocumentCameraViewController.isSupported
        #else
            false
        #endif
    }
}

/// Shows the camera or the photo library when the import asks for it, and adds what the person
/// chose there.
struct PhotoPickers: ViewModifier {
    let model: ImportModel

    @State private var picked: [PhotosPickerItem] = []

    func body(content: Content) -> some View {
        content
            .coversShell(model.requestedPicker == .library)
            .photosPicker(
                isPresented: shows(.library), selection: $picked, maxSelectionCount: max(model.roomForPhotos, 1),
                matching: .images
            )
            .onChange(of: picked) { _, items in
                guard !items.isEmpty else { return }
                picked = []
                model.addPhotos(items.enumerated().map { .picked($1, place: $0) })
            }
            #if os(iOS)
                .fullScreenCover(isPresented: shows(.camera)) {
                    ScanSheet(onFinish: { images in
                        model.addPhotos(images.enumerated().map { .scanned($1, place: $0) })
                    })
                }
            #endif
    }

    private func shows(_ picker: PhotoPicker) -> Binding<Bool> {
        Binding {
            model.requestedPicker == picker
        } set: { isShown in
            if !isShown, model.requestedPicker == picker { model.requestedPicker = nil }
        }
    }
}

extension ChosenPhoto {
    /// A photo of the library, which can have to come from iCloud first.
    fileprivate static func picked(_ item: PhotosPickerItem, place: Int) -> ChosenPhoto {
        ChosenPhoto(name: ScanImport.photoName(place)) {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                throw PreparedScan.Error.undecodable
            }
            return try PageImage.make(from: data)
        }
    }
}
