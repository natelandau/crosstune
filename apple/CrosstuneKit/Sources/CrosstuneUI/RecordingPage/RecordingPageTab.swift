import CoreGraphics
import CrosstuneAnalytics
import Foundation

/// The compact recording page's two tabs, Listen first. Every page opens on Listen.
public enum RecordingPageTab: String, CaseIterable, Identifiable, Sendable {
    case listen
    case details

    /// The tab every page opens on.
    static let opening = RecordingPageTab.listen

    public var id: Self { self }

    var label: String {
        switch self {
        case .details: RecordingPageCopy.details
        case .listen: RecordingPageCopy.listen
        }
    }

    var systemImage: String {
        switch self {
        case .details: "info.circle"
        case .listen: "waveform"
        }
    }
}

/// How the recording page lays itself out for the width of the column it sits in.
enum RecordingPageArrangement {
    /// Whether this platform's page is always wide: the Mac has no compact width.
    static var platformIsAlwaysWide: Bool {
        #if os(macOS)
            true
        #else
            false
        #endif
    }

    /// Wide where the platform is always wide, or where `allowsWide` and the column holds the
    /// practice view at its narrowest; otherwise the tab that shows. The player cannot be used
    /// while the plan holds the recording back, so Details shows then. `allowsWide` is false
    /// where the page is pushed over a compact window, which is never wide.
    static func layout(
        width: CGFloat, allowsWide: Bool, tab: RecordingPageTab, recordingPlays: Bool,
        alwaysWide: Bool = platformIsAlwaysWide
    ) -> RecordingPageLayout {
        if alwaysWide || (allowsWide && width >= RecordingScreen.minimumWidth) { return .wide }
        return recordingPlays && tab == .listen ? .listen : .details
    }

    static func showsTabs(_ layout: RecordingPageLayout) -> Bool {
        layout != .wide
    }
}
