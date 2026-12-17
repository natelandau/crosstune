import CrosstuneDesign
import SwiftUI

/// What a change of the calendar's value means.
enum DateCalendarChange: Equatable {
    /// A move to another month, which can change the system picker's value. Nothing is stored.
    case browse
    /// A tap on this day.
    case pick(Date)
}

/// The calendar every date field opens on: the system's graphical date picker, which offers no
/// day after `latest`, with Today and Clear Date under it. It closes nothing itself, so a field
/// that keeps its editor open after a pick, such as one that also takes a time, can use it too.
struct DateCalendar<Accessory: View>: View {
    /// The chosen day, or nil for an empty field. A pick reaches the owner through `onPick`.
    let selection: Date?
    /// The day to show while `selection` is nil, such as the month of a date with no day yet.
    /// Nil shows today.
    let showing: Date?
    /// The start of today, from ``latest(at:calendar:)``.
    let latest: Date
    /// Runs when a day is tapped or Today is pressed, with that day.
    let onPick: (Date) -> Void
    /// Runs when Clear Date is pressed. Nil leaves the button out, for a date that cannot be empty.
    let onClear: (() -> Void)?
    /// Sits between the calendar and Today and Clear Date, such as a time picker.
    let accessory: Accessory

    @Environment(\.spacing) private var spacing
    @Environment(\.calendar) private var environmentCalendar
    @Environment(\.timeZone) private var timeZone
    /// The picker's value, which moving between months can change without storing anything.
    @State private var shown: Date

    /// The rules the calendar follows, which take no accessory.
    private typealias Rules = DateCalendar<EmptyView>

    init(
        selection: Date?, showing: Date? = nil, latest: Date, onPick: @escaping (Date) -> Void,
        onClear: (() -> Void)?, @ViewBuilder accessory: () -> Accessory
    ) {
        self.selection = selection
        self.showing = showing
        self.latest = latest
        self.onPick = onPick
        self.onClear = onClear
        self.accessory = accessory()
        _shown = State(initialValue: Rules.opening(selection ?? showing, latest: latest))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: spacing(8)) {
            DatePicker(selection: picker, in: ...latest, displayedComponents: .date) { EmptyView() }
                .datePickerStyle(.graphical)
                .labelsHidden()
            accessory
            DateFieldFooter(pickTitle: DateFieldText.today, onPick: pickToday, onClear: onClear)
        }
        .onChange(of: selection) { shown = Rules.opening(selection ?? showing, latest: latest) }
    }

    private func pickToday() {
        shown = latest
        onPick(latest)
    }

    private var picker: Binding<Date> {
        Binding {
            shown
        } set: { next in
            let change = Rules.change(from: shown, to: next, latest: latest, calendar: deviceCalendar)
            shown = next
            if case .pick(let day) = change { onPick(day) }
        }
    }

    /// The calendar the picker pages by, in the zone it shows.
    private var deviceCalendar: Calendar {
        var calendar = environmentCalendar
        calendar.timeZone = timeZone
        return calendar
    }
}

extension DateCalendar where Accessory == EmptyView {
    /// A calendar with nothing between it and Today and Clear Date.
    init(
        selection: Date?, latest: Date, onPick: @escaping (Date) -> Void, onClear: (() -> Void)?
    ) {
        self.init(selection: selection, latest: latest, onPick: onPick, onClear: onClear) { EmptyView() }
    }

    /// The value the picker opens on. An empty field opens on today, and a stored day later than
    /// today shows as today, so the picker never holds a value outside its range.
    nonisolated static func opening(_ selection: Date?, latest: Date) -> Date {
        min(selection ?? latest, latest)
    }

    /// The start of today in `calendar`, the latest day a date field accepts. Pass the device's
    /// calendar and zone, so late evening west of UTC still offers today and never tomorrow.
    nonisolated static func latest(at now: Date = .now, calendar: Calendar = CalendarDay.gregorian) -> Date {
        calendar.startOfDay(for: now)
    }

    /// What the picker's change from `shown` to `new` means. Moving to another month can change
    /// the value: the day carries over, held at the month's last day, or held at `latest` when
    /// the carried day would be later. Any other change is a tap on a day. Pass the calendar the
    /// picker pages by.
    nonisolated static func change(from shown: Date, to new: Date, latest: Date, calendar: Calendar)
        -> DateCalendarChange
    {
        let units: Set<Calendar.Component> = [.era, .year, .month, .day]
        let before = calendar.dateComponents(units, from: shown)
        let after = calendar.dateComponents(units, from: new)
        if before.era == after.era, before.year == after.year, before.month == after.month {
            return before.day == after.day ? .browse : .pick(new)
        }
        return isMonthMove(before: before, after: after, new: new, latest: latest, calendar: calendar)
            ? .browse : .pick(new)
    }

    nonisolated private static func isMonthMove(
        before: DateComponents, after: DateComponents, new: Date, latest: Date, calendar: Calendar
    ) -> Bool {
        guard let beforeDay = before.day, let daysInMonth = calendar.range(of: .day, in: .month, for: new)?.count
        else { return false }
        let carriedDay = min(beforeDay, daysInMonth)
        if after.day == carriedDay { return true }
        guard calendar.isDate(new, inSameDayAs: latest) else { return false }
        var carried = after
        carried.day = carriedDay
        guard let carriedDate = calendar.date(from: carried) else { return false }
        return carriedDate > latest
    }
}

/// The buttons under every date field's calendar, month grid, and year grid: one that picks the
/// current day, month, or year, and Clear Date unless the date cannot be empty.
struct DateFieldFooter: View {
    let pickTitle: String
    let onPick: () -> Void
    /// Nil leaves Clear Date out.
    let onClear: (() -> Void)?

    /// The titles of the buttons the footer shows, in order.
    nonisolated static func buttonTitles(pickTitle: String, offersClear: Bool) -> [String] {
        offersClear ? [pickTitle, DateFieldText.clearDate] : [pickTitle]
    }

    var body: some View {
        HStack {
            Button(pickTitle, action: onPick)
            Spacer()
            if let onClear {
                // Clearing is an ordinary edit, so it keeps the accent like the pick, with no
                // destructive role.
                Button(DateFieldText.clearDate, action: onClear)
            }
        }
        .buttonStyle(.text)
    }
}
