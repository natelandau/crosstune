/// A value built from one period's stats, kept until the stats change rather than rebuilt on
/// every redraw. A card the pointer redraws on each move, for its detail line, keeps its cells'
/// VoiceOver labels here, since each formats a date or a duration.
@MainActor
final class PeriodStatsCache<Value> {
    private var key: PeriodStatsID?
    private var built: Value?

    /// The value for the stats `id` names, built with `build` only when `id` changed.
    func value(id: PeriodStatsID, build: () -> Value) -> Value {
        if let built, key == id { return built }
        let value = build()
        key = id
        built = value
        return value
    }
}
