import Foundation

/// The values a build configuration writes into Info.plist from `Config/*.xcconfig`.
struct AppConfiguration {
    let apiOrigin: URL
    let clerkPublishableKey: String
    let clientVersion: String
    /// Set only by a Debug build, for a local API's `/storage/...` URLs.
    let storageOrigin: URL?
    /// Set only by a Release build, so no other build sends analytics.
    let postHogToken: String?
    let postHogHost: URL?
    /// Nil leaves the app with no purchases.
    let revenueCatAPIKey: String?
    /// Where a subscription bought on the web is managed.
    let stripePortalURL: URL?
    /// The app's Apple ID, for its App Store page. Nil leaves the update prompt with no link.
    let appStoreID: String?
    /// Nil shows the import from Google Sheets as coming soon.
    let googleClientID: String?

    static let main = AppConfiguration(bundle: .main)

    init(bundle: Bundle) {
        func value(_ key: String) -> String {
            guard let value = bundle.object(forInfoDictionaryKey: key) as? String, !value.isEmpty else {
                fatalError("Info.plist has no \(key). Set it in apple/Config/*.xcconfig.")
            }
            return value
        }
        guard let origin = URL(string: value("CrosstuneAPIOrigin")) else {
            fatalError("CrosstuneAPIOrigin is not a URL.")
        }
        apiOrigin = origin
        clerkPublishableKey = value("ClerkPublishableKey")
        clientVersion = value("CFBundleShortVersionString")
        func optional(_ key: String) -> String? {
            guard let value = bundle.object(forInfoDictionaryKey: key) as? String, !value.isEmpty else { return nil }
            return value
        }
        storageOrigin = optional("CrosstuneStorageOrigin").flatMap(URL.init(string:))
        postHogToken = optional("PostHogProjectToken")
        postHogHost = optional("PostHogHost").flatMap(URL.init(string:))
        revenueCatAPIKey = optional("RevenueCatAPIKey")
        stripePortalURL = optional("StripePortalURL").flatMap(URL.init(string:))
        appStoreID = optional("CrosstuneAppStoreID")
        googleClientID = optional("GoogleClientID")
    }
}
