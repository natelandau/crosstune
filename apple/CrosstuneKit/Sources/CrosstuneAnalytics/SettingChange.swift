import CrosstuneVocabulary

/// A setting the musician changed, named as the tracking plan's settings are. Each one is also
/// a person property, so a person's current choice is always at hand.
public enum SettingChange: Sendable, Equatable {
    case instruments([String])
    case audioQuality(AudioQuality)
    case searchProviders([LinkService])
    case playFirst(PlayFirst)
    case appearance(AppearanceChoice)
    case textSize(Int)
    case tunerA4Hz(Int)
    case captureChannels(ChannelChoice)
    case appLock(AppLockChoice)
    case downloadAll(Bool)
    case newTuneStatus(TuneStatus)
    /// Whether new tunes start with a genre. The genre is free text, so it is never reported.
    case newTuneGenreSet(Bool)
    /// Whether AI may read photos, texts, or both.
    case readListsWithAI(Bool)

    public var name: String {
        switch self {
        case .instruments: "instruments"
        case .audioQuality: "audio_quality"
        case .searchProviders: "search_providers"
        case .playFirst: "play_first"
        case .appearance: "appearance"
        case .textSize: "text_size"
        case .tunerA4Hz: "tuner_a4_hz"
        case .captureChannels: "capture_channels"
        case .appLock: "app_lock"
        case .downloadAll: "download_all"
        case .newTuneStatus: "new_tune_status"
        case .newTuneGenreSet: "new_tune_genre_set"
        case .readListsWithAI: "read_lists_with_ai"
        }
    }

    public var value: AnalyticsValue {
        switch self {
        // Synced from the server, which can know an instrument before the plan does.
        case .instruments(let instruments): .strings(instruments.filter(Vocabulary.instruments.contains))
        case .searchProviders(let services): .strings(services.map(\.rawValue))
        case .audioQuality(let quality): .string(quality.rawValue)
        case .playFirst(let choice): .string(choice.rawValue)
        case .appearance(let choice): .string(choice.rawValue)
        case .captureChannels(let choice): .string(choice.rawValue)
        case .appLock(let choice): .string(choice.rawValue)
        case .textSize(let size): .int(size)
        case .tunerA4Hz(let hz): .int(hz)
        case .downloadAll(let on): .bool(on)
        case .newTuneStatus(let status): .string(status.rawValue)
        case .newTuneGenreSet(let isSet): .bool(isSet)
        case .readListsWithAI(let isAllowed): .bool(isAllowed)
        }
    }

    /// The person property that holds this setting.
    var personProperty: String { "setting_\(name)" }
}

/// The app's appearance, as the setting reports it.
public enum AppearanceChoice: String, CaseIterable, Sendable {
    case system
    case light
    case dark
}

/// The channels the microphone records, as the setting reports it.
public enum ChannelChoice: String, CaseIterable, Sendable {
    case mono
    case stereo
}

/// When the app locks, as the setting reports it.
public enum AppLockChoice: String, CaseIterable, Sendable {
    case off
    case immediately
    case fifteenMinutes = "15_minutes"
    case thirtyMinutes = "30_minutes"
    case oneHour = "1_hour"
}

/// One of the vocabulary's audio qualities. The app keeps a quality as a string, so this checks
/// it against the vocabulary rather than keeping a second list of qualities.
public struct AudioQuality: Sendable, Equatable {
    public let rawValue: String

    public init?(_ rawValue: String) {
        guard Vocabulary.audioQualities.contains(rawValue) else { return nil }
        self.rawValue = rawValue
    }
}

/// One of the vocabulary's play-first choices, checked as ``AudioQuality`` is.
public struct PlayFirst: Sendable, Equatable {
    public let rawValue: String

    public init?(_ rawValue: String) {
        guard Vocabulary.playFirsts.contains(rawValue) else { return nil }
        self.rawValue = rawValue
    }
}
