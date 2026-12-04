import CrosstuneDesign
import CrosstuneVocabulary
import SwiftUI

/// Shown in place of the app when a newer build wrote the device catalog. This build must not
/// open or delete it, so the only way on is the update.
public struct UpdateRequiredView: View {
    /// The words of the screen. The title is the update prompt's.
    public static let title = UpdatePromptText.title
    public static func message(device: String) -> String {
        "Your tunes on this \(device) were saved by a newer version of Crosstune. Update the app to open them."
    }

    @Environment(\.appStoreURL) private var appStoreURL
    @Environment(\.openURL) private var openURL

    public init() {}

    public var body: some View {
        ContentUnavailableView {
            Label(Self.title, systemImage: "arrow.down.app")
        } description: {
            Text(Self.message(device: DeviceFamily.current.name))
        } actions: {
            if let appStoreURL {
                Button(UpdatePromptText.update) { openURL(appStoreURL) }
                    .buttonStyle(.filled)
            }
        }
    }
}
