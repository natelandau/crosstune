/// A tune that an import found, before the person checks it. Every source of an import gives the
/// same values, so one review reads them all.
///
/// `==` calls a composed and a decomposed title equal, as `String` does. The import rules compare
/// titles by code point, so compare `unicodeScalars` to find the same title.
public struct FoundTune: Equatable, Sendable {
    /// The title as written, or an empty string for a link with no title.
    public var title: String
    public var alternateTitles: [String]
    public var key: String?
    public var modes: [String]
    /// The tuning of each instrument the source names.
    public var tunings: [String: String]
    /// The capo of each instrument that the source gives one for, also with no tuning beside it.
    public var capos: [String: Int64]
    /// A tuning with no instrument yet. A list gives the letters only, such as `AEAE`.
    public var looseTuning: String?
    public var status: String?
    public var genre: String?
    public var tuneType: String?
    public var timeSignature: String?
    public var partStructure: String?
    public var composerNames: [String]
    public var learnedFromNames: [String]
    public var learnedOn: String?
    public var notes: String?
    public var performer: String?
    public var links: [FoundLink]
    public var hardToRead: Bool
    /// The photo page that the tune is on.
    public var page: Int?
    public var position: PagePosition?
    /// The line as written.
    public var source: String
    /// Text from the source that has no place in the tune.
    public var notImported: [String]

    public init(
        title: String,
        alternateTitles: [String] = [],
        key: String? = nil,
        modes: [String] = [],
        tunings: [String: String] = [:],
        capos: [String: Int64] = [:],
        looseTuning: String? = nil,
        status: String? = nil,
        genre: String? = nil,
        tuneType: String? = nil,
        timeSignature: String? = nil,
        partStructure: String? = nil,
        composerNames: [String] = [],
        learnedFromNames: [String] = [],
        learnedOn: String? = nil,
        notes: String? = nil,
        performer: String? = nil,
        links: [FoundLink] = [],
        hardToRead: Bool = false,
        page: Int? = nil,
        position: PagePosition? = nil,
        source: String = "",
        notImported: [String] = []
    ) {
        self.title = title
        self.alternateTitles = alternateTitles
        self.key = key
        self.modes = modes
        self.tunings = tunings
        self.capos = capos
        self.looseTuning = looseTuning
        self.status = status
        self.genre = genre
        self.tuneType = tuneType
        self.timeSignature = timeSignature
        self.partStructure = partStructure
        self.composerNames = composerNames
        self.learnedFromNames = learnedFromNames
        self.learnedOn = learnedOn
        self.notes = notes
        self.performer = performer
        self.links = links
        self.hardToRead = hardToRead
        self.page = page
        self.position = position
        self.source = source
        self.notImported = notImported
    }
}

/// A link that came with a found tune.
public struct FoundLink: Equatable, Sendable {
    public var url: String
    public var title: String?

    public init(url: String, title: String? = nil) {
        self.url = url
        self.title = title
    }
}

/// Where a tune is on its photo page. Each side is a share of the page, from 0 to 1.
public struct PagePosition: Equatable, Sendable {
    public var left: Double
    public var top: Double
    public var right: Double
    public var bottom: Double

    public init(left: Double, top: Double, right: Double, bottom: Double) {
        self.left = left
        self.top = top
        self.right = right
        self.bottom = bottom
    }
}
