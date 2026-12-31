import CrosstuneAnalytics
import CrosstuneAudio
import CrosstuneAuth
import CrosstuneDesign
import Foundation

/// The settings this device keeps in its own defaults, as the person property values they map
/// to. A setting never chosen reads as its default.
public enum DeviceSettings {
    public static func current(defaults: UserDefaults = .standard) -> [SettingChange] {
        let appearance = defaults.string(forKey: Appearance.storageKey).flatMap(Appearance.init(rawValue:)) ?? .system
        let channels = CaptureChannels.stored(in: defaults)
        let settings: [SettingChange] = [
            .appearance(AppearanceChoice(appearance)), .textSize(defaults.integer(forKey: TextSize.storageKey)),
            .captureChannels(ChannelChoice(channels)),
        ]
        #if os(iOS)
            return settings + [.appLock(AppLockChoice(AppLock.storedActiveDelay(in: defaults)))]
        #else
            return settings
        #endif
    }
}

extension AppearanceChoice {
    init(_ appearance: Appearance) {
        self =
            switch appearance {
            case .system: .system
            case .light: .light
            case .dark: .dark
            }
    }
}

extension AppLockChoice {
    /// - Parameter delay: The time chosen, nil while the lock is off.
    init(_ delay: AppLockDelay?) {
        self =
            switch delay {
            case nil: .off
            case .immediately: .immediately
            case .fifteenMinutes: .fifteenMinutes
            case .thirtyMinutes: .thirtyMinutes
            case .oneHour: .oneHour
            }
    }
}

extension ChannelChoice {
    init(_ channels: CaptureChannels) {
        self =
            switch channels {
            case .mono: .mono
            case .stereo: .stereo
            }
    }
}
