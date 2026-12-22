// The client's own labels and rates for the API's vocabulary values: what the server
// validates, `Vocabulary.swift` already has; what only the client shows or records at,
// this file has. A value missing here fails to compile wherever it is looked up, so a new
// server value gets a deliberate label before it can reach a screen.

extension Vocabulary {
    /// The Source a Slippery-Hill import gets, the same as the server gives one.
    public static let slipperyHillSourceName = "Slippery-Hill"

    public static let instrumentLabels: [String: String] = [
        "violin": "Violin",
        "five_string_banjo": "5\u{2011}String Banjo",
        "tenor_banjo": "Tenor Banjo",
        "guitar": "Guitar",
        "mandolin": "Mandolin",
        "bouzouki": "Bouzouki",
        "mountain_dulcimer": "Mountain Dulcimer",
    ]

    /// The instrument's display name, or its raw value for one this build does not know.
    public static func instrumentLabel(_ instrument: String) -> String {
        instrumentLabels[instrument] ?? instrument
    }

    /// Either banjo's name for a musician who plays only that one.
    private static let banjoName = "Banjo"

    private static let otherBanjo = ["five_string_banjo": "tenor_banjo", "tenor_banjo": "five_string_banjo"]

    /// The instrument's name everywhere but Settings, where the musician picks between the full
    /// names. A player of one kind of banjo calls it a banjo. The kind they do not play keeps its
    /// full name, so a tune that holds a tuning for each still tells them apart. An instrument
    /// this build does not know gives its raw value.
    public static func instrumentName(_ instrument: String, played: Set<String>) -> String {
        if let other = otherBanjo[instrument], played.contains(instrument), !played.contains(other) {
            return banjoName
        }
        return instrumentLabels[instrument] ?? instrument
    }

    /// The tuning an instrument is in unless a tune says otherwise, which a row leaves unsaid.
    /// An instrument with no standard tuning always shows the one a tune holds.
    public static let standardTunings: [String: String] = [
        "violin": "Standard (GDAE)",
        "five_string_banjo": "Open G (gDGBD)",
        "guitar": "Standard (EADGBE)",
        "mandolin": "Standard (GDAE)",
    ]

    public static let statusLabels: [String: String] = [
        "known": "Known",
        "learning": "Learning",
        "want_to_learn": "Unknown",
    ]

    public static let modeLabels: [String: String] = [
        "major": "Major",
        "minor": "Minor",
        "mixolydian": "Mixolydian",
        "dorian": "Dorian",
        "modal": "Modal",
        "other": "Other",
    ]

    /// What follows a key on a row. Major reads as the key alone, as players write it.
    public static let modeAbbreviations: [String: String] = [
        "major": "",
        "minor": "m",
        "dorian": " dor",
        "mixolydian": " mix",
        "modal": " modal",
        "other": "",
    ]

    public static let providerLabels: [String: String] = [
        "youtube": "YouTube",
        "spotify": "Spotify",
        "apple_music": "Apple Music",
        "bandcamp": "Bandcamp",
        "soundcloud": "SoundCloud",
        "tidal": "TIDAL",
        "internet_archive": "Internet Archive",
        "slippery_hill": "Slippery-Hill",
        "other": "Link",
    ]

    public static let audioQualityNames: [String: String] = [
        "low": "Low",
        "standard": "Standard",
        "high": "High",
        "highest": "Highest",
    ]

    public static let audioBitrates: [String: Int] = [
        "low": 48_000,
        "standard": 64_000,
        "high": 128_000,
        "highest": 160_000,
    ]
}
