import MapKit
import SwiftUI

/// Where the map is now, also during a move. Not observed, since the map reports it on every frame
/// of a move.
final class MapMotion {
    var isMoving = false
    var shown: MapShown?
    /// What the map reported before its size was known, which its size makes whole.
    var early: MapShown?
    /// The whole map's size as last measured, its covered edges included.
    var size = CGSize.zero
    /// The size and the edges the map was last fitted to.
    private(set) var cover: MapCover?
    /// Whether the open place's pin is still to be brought clear of new edges.
    var mustUncover = false
    /// The changes of the edges and the size that came together last.
    var turn: MapTurn?
    /// Brings the open place's pin clear once the changes end.
    var settling: Task<Void, Never>?
    private let now: () -> ContinuousClock.Instant
    private let created: ContinuousClock.Instant

    init(now: @escaping () -> ContinuousClock.Instant = { .now }) {
        self.now = now
        created = now()
    }

    /// Whether the map's size is changing, or did a moment ago.
    var isTurning: Bool { turn.map { $0.isResized && now() < $0.end } ?? false }

    private var hasSize: Bool { size.width > 0 && size.height > 0 }

    /// Takes the size and the edges the map must fit now. Returns the ones it had, or `edges` with
    /// no size the first time. Nil while the map has no size, when what it had is still what to go
    /// on from.
    func fit(_ next: MapCover, orFrom edges: EdgeInsets) -> MapCover? {
        guard hasSize else { return nil }
        defer { cover = next }
        return cover ?? MapCover(size: .zero, edges: edges, openings: next.openings)
    }

    /// Takes the area the map reports. False for a report that is not true of the map as it is now:
    /// as the device turns, MapKit also reports areas and distances of the layouts it leaves.
    func take(_ region: MKCoordinateRegion, _ camera: MapCamera, byPerson: Bool) -> Bool {
        let report = MapShown(region: region, camera: camera, size: size)
        guard hasSize else {
            if shown == nil { early = report }
            return false
        }
        if let shown, shown.size != size || (isTurning && !byPerson) { return false }
        // The next change starts from where the person left the map.
        if byPerson { turn = nil }
        shown = report
        return true
    }

    /// Counts a change of the edges or the size as part of the turn under way, or as the first of
    /// a new one. One that `isAlone` belongs to no turn before it, and an opening of a place that
    /// only changes the edges belongs to none. `middle` is what a new turn keeps, or nil for the
    /// middle shown now.
    func noteChange(
        isResized: Bool, isOpening: Bool = false, isAlone: Bool = false, middle: CLLocationCoordinate2D? = nil
    ) {
        if isOpening, !isResized {
            turn = nil
            return
        }
        let isFirst = isOpening || isAlone || turn.map { $0.end <= now() } ?? true
        if isFirst { turn = shown.map { MapTurn(middle: middle ?? $0.region.center, end: now()) } }
        if isResized { turn?.isResized = true }
        turn?.end = now() + .seconds(1)
    }

    /// Whether a change keeps the middle of the clear part, rather than the ground where it is. A
    /// view made a moment ago does, since the bars around it take their final height only after it
    /// first shows. A place that opens in one still leaves the ground, for its pin to stay put.
    func keepsMiddle(isResized: Bool, isOpening: Bool) -> Bool {
        isResized || isTurning || (!isOpening && now() < created + .seconds(1))
    }
}

/// Changes of the map's edges and size with less than a second between them. When a device turns,
/// the edges can change before the size, and the size changes in steps.
struct MapTurn {
    /// The middle of the clear part before the first change.
    let middle: CLLocationCoordinate2D
    var isResized = false
    var end: ContinuousClock.Instant
}

/// What the map shows, clear of its covered edges.
struct MapShown {
    let region: MKCoordinateRegion
    let camera: MapCamera
    /// The whole map's size, which the camera's distance goes with.
    let size: CGSize
}

/// What can cover the open place's pin.
struct MapCover: Equatable {
    let size: CGSize
    let edges: EdgeInsets
    let openings: Int
}
