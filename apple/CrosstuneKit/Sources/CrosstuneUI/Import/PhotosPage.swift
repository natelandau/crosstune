import CrosstuneDesign
import SwiftUI

/// Where the person gives the photos of a list, before AI reads them.
struct PhotosPage: View {
    let model: ImportModel

    #if os(macOS)
        var body: some View {
            MacSourceLayout(intro: ImportCopy.photosIntro, guide: .photos) {
                VStack(spacing: 12) {
                    if let note = model.photosNote {
                        ImportNote(text: note, model: model)
                    }
                    VStack(spacing: 12) {
                        if !model.photos.pages.isEmpty {
                            ScrollView {
                                PhotoPagesGrid(pages: model.photos.pages)
                            }
                        }
                        Text(ImportCopy.dropPhotos)
                            .font(MacStyle.body.weight(.semibold))
                            .foregroundStyle(Palette.textPrimary)
                        PhotosAdvice(model: model, advice: ImportCopy.addEveryPage)
                        Button(ImportCopy.choosePhotosButton) { model.requestPicker(.library) }
                            .buttonStyle(.macSecondary)
                            .disabled(model.roomForPhotos == 0)
                    }
                    .multilineTextAlignment(.center)
                    .padding(16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay {
                        RoundedRectangle(cornerRadius: PageStyle.surfaceRadius)
                            .strokeBorder(Palette.borderStrong, style: PageStyle.dashedOutline)
                    }
                }
            }
        }
    #else
        @Environment(\.windowIsRegular) private var windowIsRegular

        var body: some View {
            GroupedForm {
                if let note = model.photosNote {
                    Section {
                        ImportNote(text: note, model: model)
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                    }
                }
                if windowIsRegular {
                    Section {
                        Text(ImportCopy.photosIntro)
                            .fixedSize(horizontal: false, vertical: true)
                            .listRowInsets(.horizontal, 0)
                            .listRowBackground(Color.clear)
                    }
                }
                Section {
                    if !model.photos.pages.isEmpty {
                        PhotoPagesGrid(pages: model.photos.pages)
                            .padding(.vertical, 8)
                    }
                    if windowIsRegular {
                        Text(ImportCopy.dropPhotos)
                            .font(PageStyle.body.weight(.semibold))
                        AddPhotosButtons(model: model)
                    } else {
                        AddPageButton(model: model)
                    }
                } footer: {
                    PhotosAdvice(
                        model: model, advice: windowIsRegular ? ImportCopy.addEveryPage : ImportCopy.includeEveryPage)
                }
                Section {
                    if windowIsRegular {
                        HowItWorks(guide: .photos)
                    } else {
                        ImportHelp(label: ImportCopy.helpWithPhotos, destination: ImportCopy.photosHelpURL)
                    }
                }
            }
        }
    #endif
}

/// What to photograph, and how many free reads that uses.
private struct PhotosAdvice: View {
    let model: ImportModel
    let advice: String

    var body: some View {
        VStack(alignment: .platformAdvice, spacing: 2) {
            Text(advice)
            if let left = model.reads.freeReadsLeft, left > 0 {
                Text(ImportCopy.freeReadsLeft(left, uses: model.freeReadsToUse))
            }
        }
        #if os(macOS)
            .font(MacStyle.secondary)
            .foregroundStyle(Palette.textSecondary)
        #endif
        .fixedSize(horizontal: false, vertical: true)
    }
}

extension HorizontalAlignment {
    /// The Mac centers the text of an area that takes a drop.
    fileprivate static var platformAdvice: HorizontalAlignment {
        #if os(macOS)
            .center
        #else
            .leading
        #endif
    }
}
