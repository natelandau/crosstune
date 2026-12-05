import CrosstuneVocabulary
import SwiftUI

/// The kind of device the welcome screen names in its headline.
public typealias WelcomeDevice = DeviceFamily

/// The welcome screen's words.
public enum WelcomeCopy {
    /// The headline, ending in the device the player holds.
    public static func headline(for device: WelcomeDevice) -> String {
        // "phone" rather than the product name, which reads as a brand in a headline.
        let name = device == .phone ? "phone" : device.name
        return "The tune list in your case, rebuilt for your \(name)."
    }

    static let catalogHeadline = "Filter your tunes by key, tuning, time signature, and more."
    static let recordHeadline = "Your tune list and your recordings, finally in one place."
    static let practiceHeadline = "Slow it down. Loop the hard part."
    static let listenHeadline = "Play any tune from the services you already use."
    static let tunerHeadline = "Tune up without leaving the app."

    public static let emailNotice = "Free to use. No card needed."

    public static let start = "Start"
    public static let noAccountNeeded =
        "No account needed. Add one anytime to sync your devices and use Crosstune on the web."
    public static let alreadyHaveAccount = "I already have an account"

    static let previousSlide = "Previous slide"
    static let nextSlide = "Next slide"

    /// Where `slide` sits in the carousel, as VoiceOver reads it.
    static func slidePosition(_ slide: WelcomeSlide) -> String {
        "\(slide.number) of \(WelcomeSlide.allCases.count)"
    }

    /// The name of the dot that shows `slide`.
    static func dotLabel(_ slide: WelcomeSlide) -> String {
        "Slide \(slidePosition(slide))"
    }
}

/// How the welcome screen fits Dynamic Type.
enum WelcomeLayout {
    /// The picture is fixed in size, so at the accessibility sizes it gives its room to the
    /// words and buttons.
    static func showsPicture(_ size: DynamicTypeSize) -> Bool {
        !size.isAccessibilitySize
    }

    /// The picture's unit in a pane of `pane`: the drawing spans about two thirds of the pane's
    /// width and leaves `reserved` of its height to the headline and the controls under it, never
    /// smaller than `minimum` nor larger than it reads.
    static func pictureUnit(pane: CGSize, reserved: CGFloat, minimum: CGFloat) -> CGFloat {
        let fit = min(pane.width * 0.68 / 22.4, (pane.height - reserved) / 17)
        return min(max(fit, minimum), 30)
    }

    #if os(macOS)
        static let macMinimumUnit: CGFloat = 14
    #endif

    /// The least an iPhone or iPad column or pane draws at.
    static let phoneUnit: CGFloat = 12
    /// The most a one-column window draws at, past which the drawing outgrows the words under it.
    static let columnMaximumUnit: CGFloat = 18

    /// The picture's unit in a one-column window: the stage spans the column's `width` and
    /// takes the height left once `rest`, everything in the column but the stage, has its own,
    /// so a tall phone's spare height goes to the drawing rather than to empty space. Never
    /// smaller than `phoneUnit`, so a short phone scrolls instead.
    static func columnUnit(width: CGFloat, height: CGFloat, rest: CGFloat) -> CGFloat {
        let fit = min(width / 22.4, (height - rest) / 17)
        return min(max(fit, phoneUnit), columnMaximumUnit)
    }

    /// Whether an iPhone or iPad window of `size` splits into the carousel and account panes
    /// rather than one column. Wide enough for two panes as narrow as the Mac's smallest window,
    /// and tall enough for the account without scrolling, so a phone held sideways keeps its
    /// column.
    static func splits(_ size: CGSize) -> Bool {
        size.width >= 700 && size.height >= 560
    }

    /// How much of its stage a slide drawing spans, leaving the stage a margin around it.
    static let stageContentShare: CGFloat = 0.86

    /// The space a carousel pane measures its slides' top in, which the account pane matches.
    static let slidesSpace = "welcomeSlides"
}
