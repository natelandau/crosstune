import CrosstuneAnalytics
import CrosstuneStore
import CrosstuneVocabulary
import Foundation

/// The words for the account's plan, identical to the web's.
public enum PlanText {
    nonisolated public static let group = "Plan"
    nonisolated public static let free = "Free"
    nonisolated public static let premium = "Premium"
    nonisolated public static let premiumRecordingsTitle = "Keep Every Recording with Its Tune"
    nonisolated public static let seePlan = "See Your Plan"
    nonisolated public static let premiumPlanTitle = "Crosstune Premium"
    nonisolated public static let subscribe = "Subscribe"
    nonisolated public static let periodAnnual = "Annual"
    nonisolated public static let periodMonthly = "Monthly"
    nonisolated public static let billingPeriod = "Billing Period"
    nonisolated public static let subscribeOffline = "Subscribing needs a connection."
    nonisolated public static let subscribeUnavailableTitle = "Subscribing is unavailable"
    nonisolated public static let subscribeUnavailableMessage = "Try again later."
    nonisolated public static let subscribed = "You're on Premium."
    nonisolated public static let subscribeFailedTitle = "Subscribing didn't finish"
    nonisolated public static let subscribeFailedMessage = "Try again in a moment."
    nonisolated public static let subscribePending =
        "Your purchase is waiting for approval. Premium starts once it goes through."
    nonisolated public static let restorePurchases = "Restore Purchases"
    nonisolated public static let restored = "Your App Store subscription is restored."
    nonisolated public static let nothingToRestore = "This Apple Account has no Crosstune subscription to restore."
    nonisolated public static let otherAccount =
        "This App Store subscription belongs to another Crosstune account. Sign out, then sign in with the account that subscribed."
    nonisolated public static let subscriptionHeldByAccount =
        "This subscription belongs to a Crosstune account. Sign in to use Premium."
    nonisolated public static let restoreFailedTitle = "Restoring didn't finish"
    nonisolated public static let restoreFailedMessage = "Try again in a moment."
    nonisolated public static let manageAppStore = "Manage in App Store Settings"
    nonisolated public static let manageOnTheWeb = "Manage on the Web"
    nonisolated public static let manageAtWebsite = "Manage your subscription at my.crosstune.app."
    nonisolated public static let termsOfUse = "Terms of Use"
    nonisolated public static let privacyPolicy = "Privacy Policy"
    nonisolated public static let termsURL = "https://crosstune.app/terms"
    nonisolated public static let privacyURL = "https://crosstune.app/privacy"
    nonisolated public static let premiumPitch =
        "Unlimited recordings, with 3\u{00A0}GB synced across all your devices. That's about 800 three-minute recordings."
    nonisolated public static let compareFree = "Free"
    nonisolated public static let comparePremium = "Premium"
    nonisolated public static let featureCatalog = "Tunes, lists, links, lyrics"
    nonisolated public static let featureSpeedAndPitch = "Speed and pitch control"
    nonisolated public static let featureLoops = "Repeating loops"
    nonisolated public static let featureIsolation = "Instrument isolation"
    nonisolated public static let featureTuner = "Tuner"
    nonisolated public static let featureScans = "Scans"
    nonisolated public static let storagePremium = "3\u{00A0}GB"
    nonisolated public static let storageFree = "100\u{00A0}MB"
    nonisolated public static let featureRecordings = "Recordings"
    nonisolated public static let featureSyncedStorage = "Synced storage"
    nonisolated public static let recordingsUnlimited = "Unlimited"
    nonisolated public static let buyPremium = "Buy Premium"
    nonisolated public static let onPremium = "You're on Premium"
    nonisolated public static let thanks = "Thanks for keeping Crosstune going."
    nonisolated public static let renews = "Renews"
    nonisolated public static let ends = "Ends"
    nonisolated public static let compGrant = "Premium from Crosstune"
    nonisolated public static let included = "What's included"
    nonisolated public static let includedRecord = "Unlimited recordings"
    nonisolated public static let includedRecordDetail = "From any device, saved to your tunes"
    nonisolated public static let includedEveryDevice = "Recordings on every device"
    nonisolated public static let includedEveryDeviceDetail = "Stored on our servers, 3\u{00A0}GB"
    nonisolated public static let lapsedPremiumTitle = "Your Premium has ended"
    nonisolated public static let exportThisRecording = "Export This Recording"
    nonisolated public static let exportEverything = "Export Everything"

    /// The line above Subscribe on a device with no account, naming the device.
    nonisolated public static func noAccountNeeded(device: String) -> String {
        "No account needed. Without one, recordings stay only on this \(device)."
    }

    /// The Plan group's help line on a free account, which names its recording limit.
    nonisolated public static func freeHelp(_ limit: Int) -> String {
        "Free includes your tunes, scans, and \(limit) recordings, with \(storageFree) synced. Premium adds unlimited recordings."
    }

    /// The Plan group's help line with no account, where nothing syncs.
    nonisolated public static func deviceFreeHelp(_ limit: Int) -> String {
        "Free includes your tunes, scans, and \(limit) recordings. Premium adds unlimited recordings."
    }

    /// The Plan group's help line: an account's names its synced storage, which a device without
    /// one has none of.
    nonisolated static func freeHelp(_ limit: Int, isDevice: Bool) -> String {
        isDevice ? deviceFreeHelp(limit) : freeHelp(limit)
    }

    /// The Plan sheet's line for a free account that holds as many recordings as its plan allows.
    nonisolated public static func atLimitBody(_ limit: Int) -> String {
        "You have \(limit) of \(limit) free recordings. Delete one to make room, or get Premium to record more."
    }

    /// The Plan sheet's line for an account that holds more recordings than its limit lets play.
    nonisolated public static func overLimitBody(_ limit: Int, _ counted: Int) -> String {
        "Your \(limit) oldest recordings play. Get Premium to play all \(groupedThousands(counted))."
    }

    /// The Recordings screen's count of a free account's recordings.
    nonisolated public static func freeCount(_ counted: Int, _ limit: Int) -> String {
        "\(groupedThousands(counted)) of \(limit) free recordings"
    }

    /// The Settings count of a free account's recordings.
    nonisolated public static func planCount(_ counted: Int, _ limit: Int) -> String {
        "\(groupedThousands(counted)) of \(limit) recordings"
    }

    /// The count of an account that holds more recordings than its limit lets play.
    nonisolated public static func overLimitCount(_ limit: Int, _ counted: Int) -> String {
        "\(limit) of \(groupedThousands(counted)) recordings play"
    }

    /// The count of a limited account's recordings: worded by `within` while they all play, and by how
    /// many play past the limit. Nil without a limit to count against.
    nonisolated static func limitCount(_ playing: PlayingRecordings, within: (Int, Int) -> String) -> String? {
        playing.limit.map { limit in
            playing.counted > limit ? overLimitCount(limit, playing.counted) : within(playing.counted, limit)
        }
    }

    /// The place the next recording takes, nil without a limit or with no place left.
    nonisolated static func nextPlace(_ playing: PlayingRecordings) -> String? {
        guard let limit = playing.limit, playing.counted < limit else { return nil }
        return recordingPlace(playing.counted + 1, limit)
    }

    /// The place a recording being made takes among a free account's recordings.
    nonisolated public static func recordingPlace(_ place: Int, _ limit: Int) -> String {
        "Free recording \(place) of \(limit)"
    }

    /// About how many three-minute recordings Premium's storage holds.
    nonisolated public static let premiumRecordingEstimate = 800

    /// What a recording says when it takes the last place of the free plan.
    nonisolated public static func lastPlaceFilled(_ limit: Int) -> String {
        "You have \(limit) of \(limit) free recordings. Delete one to make room, or get Premium for \(storagePremium), about \(premiumRecordingEstimate) recordings."
    }

    /// The message for picked recording files a free plan had no room for.
    nonisolated public static func notAdded(_ count: Int, _ limit: Int) -> String {
        let files = count == 1 ? "1 file was" : "\(groupedThousands(count)) files were"
        return "\(files) not added. Your free plan holds \(limit) recordings."
    }

    nonisolated public static func save(_ percent: Int) -> String { "Save \(percent)%" }

    /// How much the annual price saves against twelve monthly ones, as a whole percent. Nil when it
    /// saves less than one percent, so no badge claims a saving that is not there.
    nonisolated public static func saving(annual: Decimal, monthly: Decimal) -> Int? {
        guard monthly > 0 else { return nil }
        var percent = (1 - annual / (monthly * 12)) * 100
        var rounded = Decimal()
        NSDecimalRound(&rounded, &percent, 0, .plain)
        let whole = NSDecimalNumber(decimal: rounded).intValue
        return whole >= 1 ? whole : nil
    }

    /// The words for a purchase or restore outcome, or nil for a failure, which an alert says.
    nonisolated public static func line(_ line: PurchaseModel.Line) -> String? {
        switch line {
        case .subscribed: subscribed
        case .pending: subscribePending
        case .restored: restored
        case .nothingToRestore: nothingToRestore
        case .otherAccount: otherAccount
        case .subscriptionHeldByAccount: subscriptionHeldByAccount
        case .failed, .restoreFailed: nil
        }
    }

    nonisolated public static let perYear = "a year"
    nonisolated public static let perMonth = "a month"
    /// The auto-renewal disclosure shown beside the buy button for the selected period.
    nonisolated public static func renewalTerms(price: String, period: PurchasePeriod) -> String {
        let unit = period == .annual ? "year" : "month"
        return
            "\(price) a \(unit), renewing automatically until you cancel. Cancel anytime in your Apple Account settings, at least 24 hours before the renewal date."
    }
    nonisolated public static func annualPrice(_ price: String) -> String { "\(price) \(perYear)" }
    nonisolated public static func monthlyPrice(_ price: String) -> String { "\(price) \(perMonth)" }

    /// The plan row's name for a plan, nil while it is unknown.
    nonisolated static func name(_ plan: Plan) -> String? {
        switch plan.kind {
        case .unknown: nil
        case .free: free
        case .premium: premium
        }
    }

    /// The plan row's detail. A free account counts its recordings; with no account the row has no
    /// detail, since the help line already names the limit. A Premium one is worded as the Plan
    /// sheet's membership row: when the grant renews or ends.
    nonisolated static func detail(
        _ plan: Plan, playing: PlayingRecordings = .unknown, isDevice: Bool = false, now: Date,
        calendar: Calendar = .current, locale: Locale = .current
    ) -> String? {
        if plan.kind == .free { return isDevice ? nil : limitCount(playing, within: planCount) }
        guard plan.kind == .premium else { return nil }
        guard let row = PlanSheet.membership(plan, now: now, calendar: calendar, locale: locale), !row.value.isEmpty
        else {
            return nil
        }
        return "\(row.label) \(row.value)"
    }

    /// A day in the app's date format.
    nonisolated static func day(_ date: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        date.formatted(
            Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
                .month(.abbreviated).day().year())
    }
}
