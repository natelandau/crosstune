import Foundation

/// The words the tune page's details share.
public enum AttributeCopy {
    /// The Details section's heading.
    public static let detailsGroup = "Details"
    /// The attribute editor sheet's close, which saves the draft.
    public static let done = "Done"
    public static let listsGroup = "Lists"
    /// The Details section's accessible name.
    public static let attributesLabel = "Tune details"

    /// "Date added: Mar 5, 2024": the day the musician added a tune or a recording, in their own
    /// time zone.
    public static func addedOn(_ date: Date, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        let day = date.formatted(
            Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale, timeZone: timeZone))
        return "Date added: \(day)"
    }
}
