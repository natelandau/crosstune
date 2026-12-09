/// Lays loops out along a timeline so each has a visible mark and a touch target a finger can hit.
package enum LoopMarks {
    package struct Loop: Equatable, Sendable {
        package var id: String
        package var startMs: Int
        package var endMs: Int

        package init(id: String, startMs: Int, endMs: Int) {
            self.id = id
            self.startMs = startMs
            self.endMs = endMs
        }
    }

    package struct Mark: Equatable, Sendable {
        package var id: String
        package var markLeft: Double
        package var markWidth: Double
        package var targetLeft: Double
        package var targetWidth: Double
    }

    private static let minimumMarkWidth = 4.0

    /// The touch target of one mark `markWidth` wide from `markLeft`: at least `minTargetPoints`
    /// wide, centered on the mark, but slid inside a timeline `timelineWidth` wide where the mark
    /// sits near an end. Its width is never cut short, so on a timeline narrower than the target
    /// it runs past the trailing end.
    package static func target(
        markLeft: Double, markWidth: Double, minTargetPoints: Double, timelineWidth: Double
    ) -> (left: Double, width: Double) {
        let width = max(minTargetPoints, markWidth)
        let centered = markLeft + markWidth / 2 - width / 2
        return (max(0, min(centered, timelineWidth - width)), width)
    }

    /// Returns each loop's mark and touch target, ordered by start, then end, then id. A mark aims for a
    /// minimum width, and a target for a minimum size, centered on its mark but slid inside the timeline where
    /// the mark sits near an end. Where neighbors would overlap, both stop at the midpoint
    /// between the earlier mark's natural right edge and the later mark's natural left edge, and no edge starts
    /// before the right edge of anything placed earlier. Marks and targets never overlap and stay inside the
    /// timeline. When loops are denser than the screen allows, a mark is narrower than its minimum and a target
    /// is smaller than `minTargetPoints`, because non-overlap wins.
    package static func layout(
        lengthMs: Int, widthPoints: Double, minTargetPoints: Double, loops: [Loop]
    ) -> [Mark] {
        struct Edges {
            var id: String
            var markLeft: Double
            var markRight: Double
            var targetLeft: Double
            var targetRight: Double
        }
        let pointsPerMs = lengthMs > 0 ? widthPoints / Double(lengthMs) : 0
        func clampToTimeline(_ value: Double) -> Double { min(widthPoints, max(0, value)) }
        let ordered = loops.sorted {
            ($0.startMs, $0.endMs, $0.id) < ($1.startMs, $1.endMs, $1.id)
        }
        var edges = ordered.map { loop -> Edges in
            let naturalLeft = Double(loop.startMs) * pointsPerMs
            let width = max(minimumMarkWidth, Double(loop.endMs - loop.startMs) * pointsPerMs)
            let left = clampToTimeline(naturalLeft)
            let target = Self.target(
                markLeft: left, markWidth: width, minTargetPoints: minTargetPoints, timelineWidth: widthPoints)
            return Edges(
                id: loop.id, markLeft: left, markRight: clampToTimeline(naturalLeft + width),
                targetLeft: target.left, targetRight: clampToTimeline(target.left + target.width))
        }
        let naturalRights = edges.map(\.markRight)
        var placedMarkRight = 0.0
        var placedTargetRight = 0.0
        for index in edges.indices.dropFirst() {
            let midpoint = (naturalRights[index - 1] + edges[index].markLeft) / 2
            if midpoint > edges[index].markLeft {
                edges[index - 1].markRight = min(edges[index - 1].markRight, midpoint)
                edges[index].markLeft = midpoint
            }
            if edges[index - 1].targetRight > edges[index].targetLeft {
                edges[index - 1].targetRight = min(edges[index - 1].targetRight, midpoint)
                edges[index].targetLeft = max(edges[index].targetLeft, midpoint)
            }
            placedMarkRight = max(placedMarkRight, edges[index - 1].markLeft, edges[index - 1].markRight)
            placedTargetRight = max(
                placedTargetRight, edges[index - 1].targetLeft, edges[index - 1].targetRight)
            edges[index].markLeft = max(edges[index].markLeft, placedMarkRight)
            edges[index].targetLeft = max(edges[index].targetLeft, placedTargetRight)
        }
        return edges.map {
            Mark(
                id: $0.id, markLeft: $0.markLeft, markWidth: max(0, $0.markRight - $0.markLeft),
                targetLeft: $0.targetLeft, targetWidth: max(0, $0.targetRight - $0.targetLeft))
        }
    }
}
