import CoreGraphics
import CrosstuneDesign

/// A horizontal swipe on the iPhone's now-playing accessory, which skips through the playing
/// list or tune page as a swipe on Apple Music's does.
enum AccessorySwipe {
    enum Skip: Equatable {
        case next
        case previous
    }

    /// The skip a swipe `translation` points wide asks for: leftward past `threshold` is next,
    /// rightward is previous. Anything shorter, or a skip `allowed` does not offer, is none.
    static func skip(
        translation: CGFloat, threshold: CGFloat = PhoneStyle.swipeSkipThreshold, allowed: QueueSkips
    ) -> Skip? {
        guard abs(translation) > threshold else { return nil }
        let skip: Skip = translation < 0 ? .next : .previous
        switch skip {
        case .next: return allowed.next ? skip : nil
        case .previous: return allowed.previous ? skip : nil
        }
    }
}
