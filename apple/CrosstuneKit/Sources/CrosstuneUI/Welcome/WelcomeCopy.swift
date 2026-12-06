import SwiftUI

/// The welcome screen's words, and the sign-in words the walkthrough and the account share. Its
/// practice and tuner slides read the walkthrough's words.
public enum WelcomeCopy {
    #if os(macOS)
        static let introHeadline = "The tune list in your case, rebuilt for your Mac."

        static let catalogHeadline = "Filter your tunes by key, tuning, time signature, and more."
        static let recordHeadline = "Your tune list and your recordings, finally in one place."
        static let listenHeadline = "Play any tune from the services you already use."
    #endif

    public static let emailNotice = "Free to use. No card needed."

    public static let start = "Start"
    public static let noAccountNeeded =
        "No account needed. Add one anytime to sync your devices and use Crosstune on the web."
    public static let alreadyHaveAccount = "I already have an account"

    #if os(macOS)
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
    #endif
}

#if os(macOS)
    /// How the welcome screen fits Dynamic Type.
    enum WelcomeLayout {
        /// The picture's unit in a pane of `pane`: the drawing spans about two thirds of the pane's
        /// width and leaves `reserved` of its height to the headline and the controls under it, never
        /// smaller than `minimum` nor larger than it reads.
        static func pictureUnit(pane: CGSize, reserved: CGFloat, minimum: CGFloat) -> CGFloat {
            let fit = min(pane.width * 0.68 / 22.4, (pane.height - reserved) / 17)
            return min(max(fit, minimum), 30)
        }

        /// The smallest unit the picture draws at, below which it no longer reads.
        static let minimumUnit: CGFloat = 14

        /// How much of its stage a slide drawing spans, leaving the stage a margin around it.
        static let stageContentShare: CGFloat = 0.86

        /// The space a carousel pane measures its slides' top in, which the account pane matches.
        static let slidesSpace = "welcomeSlides"
    }
#endif
