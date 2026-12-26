import CrosstuneCommands
import MapKit
import SwiftUI

extension PlaceOfRecordings {
    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }
}

/// The area a map shows, as a value that compares.
struct MapArea: Equatable {
    let latitude: Double
    let longitude: Double
    let latitudeDelta: Double
    let longitudeDelta: Double

    init(_ region: MKCoordinateRegion) {
        latitude = region.center.latitude
        longitude = region.center.longitude
        latitudeDelta = region.span.latitudeDelta
        longitudeDelta = region.span.longitudeDelta
    }
}

/// Works out which area a map of places shows.
enum MapFraming {
    /// The least ground a map spans, in degrees, so a single place shows its surroundings.
    private static let minimumSpanDegrees = 0.02
    /// The most ground a map spans around one point it is sent to, in degrees.
    private static let pointSpanDegrees = 0.05
    /// How far past a level a zoom goes. A level rounds down, so a region exactly at one can read
    /// as the level before it.
    private static let pastLevel = 0.01

    /// The region around every coordinate, with room past the outer pins for their size. It never
    /// crosses longitude 180.
    static func fittedRegion(_ coordinates: [CLLocationCoordinate2D]) -> MKCoordinateRegion {
        let lats = coordinates.map(\.latitude)
        let lons = coordinates.map(\.longitude)
        guard let south = lats.min(), let north = lats.max(), let west = lons.min(), let east = lons.max() else {
            return MKCoordinateRegion(.world)
        }
        let center = CLLocationCoordinate2D(latitude: (south + north) / 2, longitude: (west + east) / 2)
        let span = MKCoordinateSpan(
            latitudeDelta: min(180, max(minimumSpanDegrees, (north - south) * 1.5)),
            longitudeDelta: min(360, max(minimumSpanDegrees, (east - west) * 1.5)))
        return MKCoordinateRegion(center: center, span: span)
    }

    /// The region around every coordinate, the short way around the world, for a map a person can
    /// move across longitude 180.
    static func region(around coordinates: [CLLocationCoordinate2D]) -> MKCoordinateRegion {
        let lons = coordinates.map(\.longitude).sorted()
        guard let first = lons.first, let last = lons.last else { return fittedRegion([]) }
        // The widest part of the world with no place in it is the part to leave out.
        var west = first
        var widestGap = first + 360 - last
        for (lon, next) in zip(lons, lons.dropFirst()) where next - lon > widestGap {
            west = next
            widestGap = next - lon
        }
        var region = fittedRegion(
            coordinates.map {
                CLLocationCoordinate2D(
                    latitude: $0.latitude, longitude: $0.longitude < west ? $0.longitude + 360 : $0.longitude)
            })
        if region.center.longitude > 180 { region.center.longitude -= 360 }
        return region
    }

    /// The region with every coordinate inside `margins` from the edges of a map with `size` in
    /// points, as close as that allows, the short way around the world. A map with almost no room
    /// between the margins still keeps two pins apart.
    static func region(
        around coordinates: [CLLocationCoordinate2D], in size: CGSize, margins: EdgeInsets
    ) -> MKCoordinateRegion {
        let around = region(around: coordinates)
        guard size.width > 0, size.height > 0, !coordinates.isEmpty else { return around }
        let onePointWide = CenteredMap(center: around.center, worldPt: 1)
        let offsets = coordinates.map(onePointWide.offset)
        let (xs, ys) = (offsets.map(\.x), offsets.map(\.y))
        let (west, east) = (xs.min() ?? 0, xs.max() ?? 0)
        let (north, south) = (ys.min() ?? 0, ys.max() ?? 0)
        let latitudeScale = cos(around.center.latitude * .pi / 180)
        let closestPt = min(size.width, size.height * latitudeScale) * 360 / minimumSpanDegrees
        let room = clearSize(of: size, edges: margins)
        let fittedPt = min(
            closestPt, east > west ? max(MapPinView.width, room.width) / (east - west) : closestPt,
            south > north ? max(MapPinView.width, room.height) / (south - north) : closestPt)
        let worldPt = max(fittedPt, size.width, size.height)
        return CenteredMap(center: around.center, worldPt: worldPt)
            .moved(
                x: (west + east) / 2 * worldPt - (margins.leading - margins.trailing) / 2,
                y: (north + south) / 2 * worldPt - (margins.top - margins.bottom) / 2
            )
            .region(in: size)
    }

    /// The region that shows a group's places as more than one pin, on a map with `size` in points.
    static func region(splitting members: [PinInput], in size: CGSize) -> MKCoordinateRegion {
        guard let first = members.first, size.width > 0 else {
            return region(around: members.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) })
        }
        return CenteredMap(
            center: CLLocationCoordinate2D(latitude: first.lat, longitude: first.lon),
            worldPt: max(size.width, worldWidthPt(level: splitLevel(members) + pastLevel))
        )
        .region(in: size)
    }

    /// The region with `point` in the middle, close enough to tell the streets. A map that is
    /// closer already keeps its zoom. `shown` is the area the map shows now, nil before it shows one.
    static func region(
        showing point: CLLocationCoordinate2D, from shown: MKCoordinateRegion?, in size: CGSize
    ) -> MKCoordinateRegion {
        let lonDelta = min(pointSpanDegrees, shown?.span.longitudeDelta ?? pointSpanDegrees)
        guard size.width > 0, lonDelta > 0 else {
            return MKCoordinateRegion(
                center: point,
                span: MKCoordinateSpan(latitudeDelta: pointSpanDegrees, longitudeDelta: pointSpanDegrees))
        }
        return CenteredMap(center: point, worldPt: size.width * 360 / lonDelta).region(in: size)
    }

    /// The region `levels` closer about the same middle, or wider for fewer than none. It stops at
    /// the closest and the widest a map goes, and is nil when the map is there already, since MapKit
    /// reports no move to a zoom it cannot show. `size` is the map's in points.
    static func region(
        _ shown: MKCoordinateRegion, zoomedBy levels: Double, in size: CGSize
    ) -> MKCoordinateRegion? {
        guard size.height > 0, let map = CenteredMap(showing: shown, widthPt: size.width) else { return nil }
        let widestPt = max(size.width, size.height)
        let closestPt = worldWidthPt(level: closestLevel + 1)
        let zoomedPt = min(closestPt, max(widestPt, map.worldPt * exp2(levels)))
        // Less than a hundredth is a rounding difference.
        guard levels > 0 ? zoomedPt > map.worldPt * 1.01 : zoomedPt < map.worldPt * 0.99 else { return nil }
        return CenteredMap(center: shown.center, worldPt: zoomedPt).region(in: size)
    }

    /// The region that leaves the ground where it is, at the same zoom, as what covers the map
    /// changes. `shown` is the area clear of the `former` edges, and the result is the area clear of
    /// `now`. `size` is the whole map's in points.
    static func region(
        _ shown: MKCoordinateRegion, clearOf former: EdgeInsets, thenOf now: EdgeInsets, in size: CGSize
    ) -> MKCoordinateRegion {
        let clear = clearSize(of: size, edges: now)
        guard clear.width > 0, clear.height > 0,
            let map = CenteredMap(showing: shown, widthPt: clearSize(of: size, edges: former).width)
        else { return shown }
        return map.moved(
            x: ((now.leading - now.trailing) - (former.leading - former.trailing)) / 2,
            y: ((now.top - now.bottom) - (former.top - former.bottom)) / 2
        )
        .region(in: clear)
    }

    /// The region with the same center and zoom as the part of a map that is clear changes size, as
    /// when a device turns. `shown` is the area of the `former` size in points.
    static func region(
        _ shown: MKCoordinateRegion, resizedFrom former: CGSize, to now: CGSize
    ) -> MKCoordinateRegion {
        guard now.width > 0, now.height > 0, let map = CenteredMap(showing: shown, widthPt: former.width) else {
            return shown
        }
        return map.region(in: now)
    }

    /// `camera` over `center`, at the same zoom, on a map whose whole size goes from `former` to
    /// `now`. A camera shows the same ground from top to bottom at one distance, so the same zoom on
    /// a lower map is a shorter distance. A flat map stretches the ground more toward the poles, so
    /// it is a shorter distance there too.
    static func camera(
        _ camera: MapCamera, movedTo center: CLLocationCoordinate2D, resizedFrom former: CGSize, to now: CGSize
    ) -> MapCamera {
        var moved = camera
        moved.distance *= cos(center.latitude * .pi / 180) / cos(camera.centerCoordinate.latitude * .pi / 180)
        if former.height > 0, now.height > 0 { moved.distance *= now.height / former.height }
        moved.centerCoordinate = center
        return moved
    }

    /// The part of a map with `size` in points that `edges` leave clear.
    static func clearSize(of size: CGSize, edges: EdgeInsets) -> CGSize {
        CGSize(
            width: max(0, size.width - edges.leading - edges.trailing),
            height: max(0, size.height - edges.top - edges.bottom))
    }

    /// The corner where MapKit draws Apple's mark and legal link, measured from the top leading
    /// corner of the part that `edges` leave clear. `size` is the whole map's in points. MapKit does
    /// not say where they are, and they do not grow with the text size.
    static func legalLinkArea(in size: CGSize, clearOf edges: EdgeInsets) -> CGRect {
        let area = CGSize(width: 120, height: 36)
        let foot = clearSize(of: size, edges: edges).height
        return CGRect(origin: CGPoint(x: 0, y: foot - area.height), size: area)
    }

    /// The pin a tap at `point` reaches, nil on the map alone. `point` is measured from the corner of
    /// the whole map, whose size in points is `size` and which shows `shown` in the part that `edges`
    /// leave clear.
    static func pin(
        at point: CGPoint, among pins: [MapPin], in shown: MKCoordinateRegion, clearOf edges: EdgeInsets, size: CGSize
    ) -> MapPin? {
        let clear = clearSize(of: size, edges: edges)
        guard let map = CenteredMap(showing: shown, widthPt: clear.width) else { return nil }
        let (right, down) = (point.x - edges.leading - clear.width / 2, point.y - edges.top - clear.height / 2)
        // Pins are drawn a whole pin apart, so no point is in two of them.
        return pins.first { pin in
            let (x, y) = map.offset(of: pin.coordinate)
            return hypot(right - x - pin.offset.x, down - y - pin.offset.y) <= MapPinView.width / 2
        }
    }

    /// Whether `point` is in the part of a map that `edges` leave clear, where the map shows `shown`.
    /// `size` is the whole map's in points.
    static func isClear(
        _ point: CLLocationCoordinate2D, in shown: MKCoordinateRegion, of edges: EdgeInsets, size: CGSize
    ) -> Bool {
        let clear = clearSize(of: size, edges: edges)
        guard let map = CenteredMap(showing: shown, widthPt: clear.width) else { return false }
        let fromCenter = map.offset(of: point)
        return abs(fromCenter.x) <= clear.width / 2 && abs(fromCenter.y) <= clear.height / 2
    }

    /// The region that brings `point` inside `margins` from the edges of a map that shows `shown`.
    /// The map moves only as far as that takes, at the same zoom. Nil when the point is there
    /// already. `size` is the map's in points. Margins with no room between them give the middle of
    /// where they meet.
    static func region(
        _ shown: MKCoordinateRegion, uncovering point: CLLocationCoordinate2D, in size: CGSize, margins: EdgeInsets
    ) -> MKCoordinateRegion? {
        guard size.height > 0, let map = CenteredMap(showing: shown, widthPt: size.width) else { return nil }
        let (x, y) = map.offset(of: point)
        let middleX = (margins.leading - margins.trailing) / 2
        let middleY = (margins.top - margins.bottom) / 2
        let roomX = max(0, (size.width - margins.leading - margins.trailing) / 2)
        let roomY = max(0, (size.height - margins.top - margins.bottom) / 2)
        let moveX = x - min(middleX + roomX, max(middleX - roomX, x))
        let moveY = y - min(middleY + roomY, max(middleY - roomY, y))
        // Less than one screen point is a rounding difference.
        guard abs(moveX) >= 1 || abs(moveY) >= 1 else { return nil }
        return map.moved(x: moveX, y: moveY).region(in: size)
    }

    /// The zoom level of a map that shows `region` across `widthPt` points.
    static func level(of region: MKCoordinateRegion, widthPt: Double) -> Double {
        pinLevel(worldWidthPt: widthPt * 360 / region.span.longitudeDelta)
    }

    /// Whether a map of `region` shows none of the places, so it has to move to show any.
    static func needsReframe(places: [CLLocationCoordinate2D], in region: MKCoordinateRegion) -> Bool {
        !places.isEmpty && !places.contains { contains(region, $0) }
    }

    /// Whether a map that shows `shown` is where a move to `goal` ends. A map fits the goal's wider
    /// side, so only one side of the two areas is the same.
    static func isAt(_ goal: MKCoordinateRegion, shown: MKCoordinateRegion) -> Bool {
        func isNear(_ a: Double, _ b: Double) -> Bool { abs(a - b) <= b / 50 }
        return longitudeDistance(shown.center, goal.center) <= goal.span.longitudeDelta / 50
            && abs(shown.center.latitude - goal.center.latitude) <= goal.span.latitudeDelta / 50
            && (isNear(shown.span.longitudeDelta, goal.span.longitudeDelta)
                || isNear(shown.span.latitudeDelta, goal.span.latitudeDelta))
    }

    /// Whether a map sent from `start` to `target` that reports `region` has arrived, and not only
    /// set off. It compares longitudes alone: a map that cannot zoom out as far as `target` keeps
    /// the longitude, but moves toward the equator so it does not show past a pole.
    static func hasArrived(
        _ region: MKCoordinateRegion, at target: MKCoordinateRegion, from start: MKCoordinateRegion
    ) -> Bool {
        let remaining = longitudeDistance(region.center, target.center)
        // When both have the same longitude, the two distances differ only by rounding.
        return remaining <= longitudeDistance(region.center, start.center)
            || remaining <= target.span.longitudeDelta / 100
    }

    static func contains(_ region: MKCoordinateRegion, _ point: CLLocationCoordinate2D) -> Bool {
        longitudeDistance(region.center, point) <= region.span.longitudeDelta / 2
            && abs(point.latitude - region.center.latitude) <= region.span.latitudeDelta / 2
    }

    /// The degrees between two longitudes, the short way around the world.
    private static func longitudeDistance(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        abs(longitudeOffset(from: a, to: b))
    }

    /// The degrees east from one longitude to another, the short way around the world.
    fileprivate static func longitudeOffset(
        from start: CLLocationCoordinate2D, to end: CLLocationCoordinate2D
    ) -> Double {
        (end.longitude - start.longitude).remainder(dividingBy: 360)
    }
}

/// A flat map by its middle and its zoom, which is the width of the whole world in points.
private struct CenteredMap {
    let center: CLLocationCoordinate2D
    let worldPt: Double

    init(center: CLLocationCoordinate2D, worldPt: Double) {
        self.center = center
        self.worldPt = worldPt
    }

    /// The map that shows `region` across `widthPt` points. Nil when either has no width.
    init?(showing region: MKCoordinateRegion, widthPt: Double) {
        guard widthPt > 0, region.span.longitudeDelta > 0 else { return nil }
        self.init(center: region.center, worldPt: widthPt * 360 / region.span.longitudeDelta)
    }

    /// The area it shows at `size` in points.
    func region(in size: CGSize) -> MKCoordinateRegion {
        let longitudeDelta = size.width * 360 / worldPt
        // A little less than the map's height, so the width alone sets the zoom.
        let latitudeDelta = longitudeDelta * cos(center.latitude * .pi / 180) * 0.9 * size.height / size.width
        return MKCoordinateRegion(
            center: center,
            span: MKCoordinateSpan(
                latitudeDelta: min(180, latitudeDelta), longitudeDelta: min(360, longitudeDelta)))
    }

    /// How far right and down of the middle `point` is, in points.
    func offset(of point: CLLocationCoordinate2D) -> (x: Double, y: Double) {
        (
            MapFraming.longitudeOffset(from: center, to: point) / 360 * worldPt,
            (worldY(latitude: point.latitude) - worldY(latitude: center.latitude)) * worldPt
        )
    }

    /// The map with its middle moved right and down by points.
    func moved(x: Double, y: Double) -> CenteredMap {
        CenteredMap(
            center: CLLocationCoordinate2D(
                latitude: latitude(worldY: worldY(latitude: center.latitude) + y / worldPt),
                longitude: (center.longitude + x / worldPt * 360).remainder(dividingBy: 360)),
            worldPt: worldPt)
    }
}
