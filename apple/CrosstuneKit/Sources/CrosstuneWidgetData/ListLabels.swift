import CrosstuneVocabulary

/// List words that the app's screens and the List widget both show. They live here, outside the
/// app's UI module, so the widget extension can read them.
public enum ListLabels {
    /// The name of the app's lists screen.
    public static let title = "Lists"
    public static let shuffle = "Shuffle"

    /// "1 tune" or "3 tunes": a number of tunes in running text, such as a message or a row.
    public static func tunes(_ count: Int) -> String {
        count == 1 ? "1 tune" : "\(groupedThousands(count)) tunes"
    }

    /// "2 of 12": a place among a count, for the playing tune and for the page.
    public static func position(_ position: Int, of count: Int) -> String {
        "\(groupedThousands(position)) of \(groupedThousands(count))"
    }

    /// "1 Tune" or "3 Tunes": a number of tunes inside a control label, which takes title case.
    public static func tunesTitleCase(_ count: Int) -> String {
        count == 1 ? "1 Tune" : "\(groupedThousands(count)) Tunes"
    }
}
