import CrosstuneDesign
import SwiftUI

/// The ways to add photos beside each other, in a regular iPad window.
struct AddPhotosButtons: View {
    let model: ImportModel

    var body: some View {
        HStack(spacing: 12) {
            if PhotoPicker.hasCamera {
                Button(ImportCopy.takePhoto) { model.requestPicker(.camera) }
            }
            Button(ImportCopy.choosePhotosButton) { model.requestPicker(.library) }
        }
        .buttonStyle(.tinted)
        .disabled(model.roomForPhotos == 0)
    }
}

/// Adds one more page, from the camera where there is one, or from the photo library.
struct AddPageButton: View {
    let model: ImportModel

    var body: some View {
        Group {
            if PhotoPicker.hasCamera {
                Menu {
                    Button(ImportCopy.takePhoto, systemImage: "camera") { model.requestPicker(.camera) }
                    Button(ImportCopy.choosePhotos, systemImage: "photo") { model.requestPicker(.library) }
                } label: {
                    Label(ImportCopy.addPage, systemImage: "plus")
                }
                .tintedButtonMenuAppearance()
            } else {
                Button(ImportCopy.addPage, systemImage: "plus") { model.requestPicker(.library) }
                    .buttonStyle(.tinted)
            }
        }
        .disabled(model.roomForPhotos == 0)
    }
}
