import CrosstuneDesign
import StoreKit
import SwiftUI

/// Shown when a newer build wrote a local store: in place of the app for the session's own store,
/// and inside the kept-data screens for a kept one. This build must not open or delete it, so the
/// only way on is the update.
public struct UpdateRequiredView: View {
    /// The words of the screen. The title is the update prompt's.
    public static let title = UpdatePromptText.title
    public static let message =
        "This device last ran a newer version of Crosstune, and this version can't open your data safely. Update Crosstune to keep using it. Your recordings and edits stay on this device until you do."

    @Environment(\.appStoreURL) private var appStoreURL
    @Environment(\.testFlightURL) private var testFlightURL
    @Environment(\.openURL) private var openURL
    /// Nil until StoreKit says where this build came from.
    @State private var isTestFlight: Bool?

    private var destination: URL? {
        Self.destination(isTestFlight: isTestFlight, appStoreURL: appStoreURL, testFlightURL: testFlightURL)
    }

    public init() {}

    public var body: some View {
        ContentUnavailableView {
            Label(Self.title, systemImage: "arrow.down.app")
        } description: {
            Text(Self.message)
        } actions: {
            if appStoreURL != nil {
                Button(UpdatePromptText.update, action: openUpdate)
                    .buttonStyle(.filled)
                    .disabled(destination == nil)
            }
        }
        .task { isTestFlight = await Self.isTestFlightBuild(environment: Self.installedEnvironment) }
    }

    private func openUpdate() {
        guard let destination else { return }
        openURL(destination)
    }

    /// The page the Update button opens: the TestFlight page for a TestFlight build, so the update
    /// is the next TestFlight build, and the App Store page otherwise. Nil while `isTestFlight` is
    /// not known yet, so a quick tap never sends a tester to the App Store.
    static func destination(isTestFlight: Bool?, appStoreURL: URL?, testFlightURL: URL?) -> URL? {
        guard let isTestFlight else { return nil }
        return isTestFlight ? testFlightURL ?? appStoreURL : appStoreURL
    }

    /// Whether this build came from TestFlight, which StoreKit reports as the sandbox environment.
    /// A failed or unverified read counts as the App Store, which is the safe place to send someone.
    static func isTestFlightBuild(environment: () async throws -> AppStore.Environment) async -> Bool {
        (try? await environment()) == .sandbox
    }

    private static func installedEnvironment() async throws -> AppStore.Environment {
        switch try await AppTransaction.shared {
        case .verified(let transaction): transaction.environment
        case .unverified: .production
        }
    }
}
