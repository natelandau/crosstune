import CrosstuneDesign
import CrosstuneVocabulary
import SwiftUI
import UniformTypeIdentifiers

/// Exports the zip `model` builds and hands it to the share sheet on iPhone and iPad, or a save
/// panel on the Mac, with its progress and any failure under the button.
struct ExportRecordingsButton: View {
    nonisolated static let oneItemTitle = "Export 1 Item"

    /// The button's text, counting every item the screen lists.
    nonisolated static func title(count: Int) -> String {
        count == 1 ? oneItemTitle : "Export \(groupedThousands(count)) Items"
    }

    let model: ExportDataModel
    /// How many items the screen lists.
    let itemCount: Int

    @Environment(\.spacing) private var spacing

    #if os(macOS)
        @State private var panelShown = false
    #endif

    var body: some View {
        VStack(spacing: spacing(8)) {
            Button(Self.title(count: itemCount)) { model.start() }
                .buttonStyle(.tinted)
                .disabled(!model.canStart)
            if let progress = model.progress, let text = model.progressText {
                CountedProgressView(text: text, progress: progress)
            }
            if let failure = model.failure {
                FailureText(failure)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .task { await model.followCounts() }
        .onDisappear { model.abandonRun() }
        #if os(macOS)
            .coversShell(model.exported != nil)
            .fileExporter(
                isPresented: $panelShown, item: model.exported.map { ExportedFile(url: $0, type: .zip) },
                contentTypes: [.zip], defaultFilename: model.exported?.lastPathComponent,
                onCompletion: { _ in model.finishHandOff() }, onCancellation: { model.finishHandOff() }
            )
            // The panel shows once per zip, and the zip waits for the completion handlers.
            .onChange(of: model.exported) { panelShown = model.exported != nil }
        #else
            .coversShell(model.exported != nil)
            .shareSheet(model.exported) { _ in model.finishHandOff() }
        #endif
    }
}
