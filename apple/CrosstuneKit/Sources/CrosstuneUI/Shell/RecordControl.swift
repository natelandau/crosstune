import CrosstuneDesign
import CrosstuneWidgetData
import SwiftUI

/// The names every record control shares. Recording is an action, not a destination: on
/// iPhone, and at regular width from iPadOS 27, it takes the tab bar's separated slot but never
/// stays selected.
public enum RecordControl {
    /// What a record control is called for VoiceOver and in help tags.
    public static let label = "Start a new recording"
    /// The short name, for menus and toolbars. It says the press starts recording at once.
    public static let title = "Start Recording"
    /// The shortest name, for the Mac sidebar's record button, the iPad's Record tab, and the
    /// iPadOS 26 bottom bar, whose help tag or VoiceOver name gives the full one.
    public static let shortLabel = RecordingLabels.record
    public static let systemImage = "record.circle"
    /// The help tag of a Mac record button that the app's ⌘R also starts.
    public static let helpWithShortcut = "\(label) (⌘R)"
}

/// Remembers whether the record control has pulsed for an empty Recordings screen on this
/// device, so it pulses only the first time.
///
/// Kept in `UserDefaults` rather than the synced store: the rule is about this device.
@MainActor
final class RecordPulseHistory {
    static let key = "recordControl.pulsed"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Record the pulse, so a later empty Recordings screen leaves the control still. True only the
    /// first time on the device, when the caller should play it.
    func claimFirstPulse() -> Bool {
        guard !defaults.bool(forKey: Self.key) else { return false }
        defaults.set(true, forKey: Self.key)
        return true
    }
}

#if os(iOS)
    extension RecordControl {
        /// Whether Record is a tab. iPadOS 26 has no prominent role, and the search role the
        /// iPhone falls back to draws a search field in the iPad's bars, so the iPad bottom bar keeps
        /// Record there.
        static var isTab: Bool {
            if #available(iOS 27, *) { true } else { false }
        }

        /// The role that sets the Record tab apart in its own circle at the bar's trailing end.
        static var tabRole: TabRole {
            if #available(iOS 27, *) { .prominent } else { .search }
        }

        /// The Record tab's dot. A bar redraws a template glyph in its own colors, so the dot is
        /// drawn red up front; it draws an original image the same whether or not its tab is
        /// disabled, so a covered tab shows it is disabled with a dimmed dot of its own.
        static func tabDot(enabled: Bool) -> UIImage {
            enabled ? enabledDot : coveredDot
        }

        /// The dot partway through one attention pulse, for each frame of the pulse, or the dot
        /// alone outside one. A tab bar item takes an image, not a view, so the pulse is a run of
        /// images.
        static func tabDot(enabled: Bool, pulseFrame: Int?) -> UIImage {
            guard enabled, let pulseFrame, pulseFrames.indices.contains(pulseFrame) else {
                return tabDot(enabled: enabled)
            }
            return pulseFrames[pulseFrame]
        }

        /// Drawn once and kept, so a pulse never renders while it plays.
        private static let pulseFrames: [UIImage] = (0..<Motion.recordTabPulseFrameCount).map { frame in
            pulsedDot(progress: CGFloat(frame) / CGFloat(Motion.recordTabPulseFrameCount - 1))
        }

        /// The dot `progress` of the way through one pulse: it fades, then returns to rest. Only
        /// its color changes: a bar draws a drawn image smaller than the symbol, and a larger image
        /// shrinks to fit, so a ring or a change of size would move the dot.
        private static func pulsedDot(progress: CGFloat) -> UIImage {
            dot(UIColor(Palette.record).withAlphaComponent(1 - Motion.recordTabPulseFade * sin(.pi * progress)))
        }

        private static let enabledDot = dot(UIColor(Palette.record))
        private static let coveredDot = dot(UIColor(Palette.record).withAlphaComponent(0.35))

        private static func dot(_ color: UIColor) -> UIImage {
            if let glyph = UIImage(systemName: "circle.fill") {
                return glyph.withTintColor(color, renderingMode: .alwaysOriginal)
            }
            return UIGraphicsImageRenderer(size: CGSize(width: 24, height: 24)).image { context in
                color.setFill()
                context.cgContext.fillEllipse(in: CGRect(x: 2, y: 2, width: 20, height: 20))
            }
        }
    }

    /// Plays the record tab's attention pulse, `Motion.pulseRepeats` times, frame by frame, for a
    /// shell to draw in its record tab.
    @MainActor @Observable
    final class RecordTabPulse {
        /// The pulse frame the record tab draws, or nil while it rests.
        private(set) var frame: Int?
        /// Changes each time the pulse starts, for a record button drawn as a view rather than a
        /// tab, which pulses through `attentionPulse(trigger:)`.
        private(set) var plays = 0
        @ObservationIgnored private var playing: Task<Void, Never>?

        /// Start the pulse over. A caller under Reduce Motion leaves the tab still instead.
        func play() {
            playing?.cancel()
            plays += 1
            playing = Task { [weak self] in
                let interval = Motion.ringPulseDuration / Motion.recordTabPulseFrameCount
                for _ in 0..<Motion.pulseRepeats {
                    for frame in 0..<Motion.recordTabPulseFrameCount {
                        // Stops once the shell that drew the tab has gone.
                        guard let self else { return }
                        self.frame = frame
                        guard await motionPause(for: interval) else { return }
                    }
                }
                self?.frame = nil
            }
        }
    }

    /// The record tab's dot, pulsing while `pulse` plays. Its own view, so only the dot redraws
    /// for each frame of the pulse, not the shell around it.
    struct RecordTabDot: View {
        let pulse: RecordTabPulse
        let enabled: Bool

        var body: some View {
            Image(uiImage: RecordControl.tabDot(enabled: enabled, pulseFrame: pulse.frame))
        }
    }

    extension EnvironmentValues {
        /// Pulses the shell's record control, to draw the eye to it from a screen that names it. Nil
        /// while the control is disabled.
        @Entry var pulseRecordControl: MenuAction?
    }

    extension View {
        /// Offers `pulse` to the screens inside, through `pulseRecordControl`, while the record
        /// control is `enabled`. A disabled control cannot show a pulse, so it offers none to spend.
        func offersRecordPulse(_ pulse: RecordTabPulse, enabled: Bool) -> some View {
            environment(
                \.pulseRecordControl,
                enabled ? MenuAction(id: ObjectIdentifier(pulse)) { [pulse] in pulse.play() } : nil
            )
        }
    }
#endif

/// The record button in the Mac toolbar while the sidebar, which holds the Mac's own, is
/// collapsed.
public struct RecordToolbarButton: View {
    private let action: @MainActor () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var presses = 0

    public init(action: @escaping @MainActor () -> Void) {
        self.action = action
    }

    public var body: some View {
        Button {
            presses += 1
            action()
        } label: {
            Label {
                Text(RecordControl.title)
            } icon: {
                // A toolbar draws its glyphs in the label color whatever the tint.
                Image(systemName: RecordControl.systemImage)
                    .foregroundStyle(Palette.record)
            }
        }
        // The toolbar's own button, wherever the app places it.
        .buttonStyle(.automatic)
        .symbolEffect(.bounce, value: reduceMotion ? 0 : presses)
        .accessibilityLabel(RecordControl.label)
        .help(RecordControl.label)
    }
}

#if os(macOS)
    /// The record button pinned to the foot of the Mac sidebar, as in Voice Memos: always in
    /// view, whatever the content column shows. A Tinted button led by the record dot, which
    /// bounces once on a press.
    struct SidebarRecordButton: View {
        let action: @MainActor () -> Void

        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var presses = 0

        /// The sidebar list's inset from its edges, so the button lines up with the rows'
        /// selection.
        static let rowInset: CGFloat = 10
        private static let dotDiameter: CGFloat = 10

        var body: some View {
            Button {
                presses += 1
                action()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "circle.fill")
                        .font(.system(size: Self.dotDiameter))
                        .foregroundStyle(Palette.record)
                        .symbolEffect(.bounce, value: reduceMotion ? 0 : presses)
                        .accessibilityHidden(true)
                    Text(RecordControl.shortLabel)
                }
            }
            .buttonStyle(.tinted)
            .accessibilityLabel(RecordControl.label)
            .help(RecordControl.helpWithShortcut)
        }
    }

    extension EnvironmentValues {
        /// Starts a recording from a screen's own Record button, reported with that screen as its
        /// source. Nil while the shell offers no record button.
        @Entry var startRecording: MenuAction?
    }
#endif
