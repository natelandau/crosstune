import Foundation

/// A place to draw on the map.
public struct PinInput: Hashable, Sendable {
    public let key: String
    public let lat: Double
    public let lon: Double
    /// How many recordings the place holds.
    public let count: Int

    public init(key: String, lat: Double, lon: Double, count: Int) {
        self.key = key
        self.lat = lat
        self.lon = lon
        self.count = count
    }
}

/// Where a pin is drawn from its point, in points, with `y` down.
public struct PinOffset: Hashable, Sendable {
    public let x: Double
    public let y: Double

    public static let zero = PinOffset(x: 0, y: 0)
}

/// One pin, for one place or for several near each other.
public struct PinGroup: Hashable, Sendable {
    /// The keys of the places the pin stands for.
    public let members: [String]
    public let lat: Double
    public let lon: Double
    public let count: Int
    public let offset: PinOffset
}

/// Two pins whose points are closer than this, in points, are drawn as one.
public let pinJoinPt = 44.0
/// The level at which every place has its own pin.
public let closestLevel = 19.0

private let worldWidthAtLevel0Pt = 256.0
private let levelStep = 0.5
/// The Web Mercator square ends here. A pole has no point on it.
private let maxLatitude = 85.0511287798066

/// Neighbors on one circle are exactly the join distance apart, give or take rounding.
private let roundingPt = 1e-6

/// A point on the map, as a fraction of the world's width.
private struct MapPoint {
    let x: Double
    let y: Double

    /// The distance as a fraction of the world's width, the short way around.
    func distance(to other: MapPoint) -> Double {
        let across = abs(x - other.x)
        return hypot(min(across, 1 - across), y - other.y)
    }
}

private struct MapPlace {
    let place: PinInput
    let point: MapPoint

    init(_ place: PinInput) {
        self.place = place
        point = MapPoint(x: (place.lon + 180) / 360, y: worldY(latitude: place.lat))
    }
}

/// Places with a pin each, evenly from the top, clockwise, on the smallest circle around the
/// first one's point that keeps them apart.
private struct PinCircle {
    let places: [MapPlace]
    let radiusPt: Double
    let offsets: [PinOffset]
    let pins: [MapPoint]

    init(_ places: [MapPlace], worldWidthPt: Double) {
        let center = places[0].point
        let radiusPt = places.count == 1 ? 0 : pinJoinPt / (2 * sin(.pi / Double(places.count)))
        let offsets = places.indices.map { index in
            let angle = 2 * .pi * Double(index) / Double(places.count)
            return PinOffset(x: radiusPt * sin(angle), y: -radiusPt * cos(angle))
        }
        self.places = places
        self.radiusPt = radiusPt
        self.offsets = offsets
        pins = offsets.map { MapPoint(x: center.x + $0.x / worldWidthPt, y: center.y + $0.y / worldWidthPt) }
    }

    func touches(_ other: PinCircle, worldWidthPt: Double) -> Bool {
        let tooClosePt = pinJoinPt - roundingPt
        let centersPt = places[0].point.distance(to: other.places[0].point) * worldWidthPt
        // Most circles are too far apart for any pins to touch, which saves comparing every pin.
        guard centersPt < radiusPt + other.radiusPt + pinJoinPt else { return false }
        return pins.contains { pin in
            other.pins.contains { pin.distance(to: $0) * worldWidthPt < tooClosePt }
        }
    }
}

/// The zoom level of a map whose whole world is `worldWidthPt` wide, for `groupPins`. It rounds
/// down, so places count as closer than they are and drawn pins never touch.
public func pinLevel(worldWidthPt: Double) -> Double {
    let level = log2(worldWidthPt / worldWidthAtLevel0Pt)
    return max(0, min(closestLevel, (level / levelStep).rounded(.down) * levelStep))
}

/// The width in points of the whole world at `level`, to zoom a map to it.
public func worldWidthPt(level: Double) -> Double {
    worldWidthAtLevel0Pt * exp2(level)
}

/// How far down a flat map of the world `latitude` is, from 0 to 1.
public func worldY(latitude: Double) -> Double {
    let radians = max(-maxLatitude, min(maxLatitude, latitude)) * .pi / 180
    return 0.5 - asinh(tan(radians)) / (2 * .pi)
}

/// The latitude `worldY` down a flat map of the world, the inverse of ``worldY(latitude:)``.
public func latitude(worldY: Double) -> Double {
    max(-maxLatitude, min(maxLatitude, atan(sinh(.pi * (1 - 2 * worldY))) * 180 / .pi))
}

/// Largest first, then by key in UTF-16 order, as the web client sorts them.
private func isBefore(_ a: PinInput, _ b: PinInput) -> Bool {
    a.count == b.count ? a.key.utf16.lexicographicallyPrecedes(b.key.utf16) : a.count > b.count
}

/// Join places too near each other to tap apart into one pin. At the closest level each place has
/// its own pin, and places too near each other go on a circle. The result depends on the level
/// only, so moving the map never changes the pins.
public func groupPins(_ places: [PinInput], level: Double) -> [PinGroup] {
    let worldWidthPt = worldWidthPt(level: level)
    let joinDistance = pinJoinPt / worldWidthPt
    var groups: [[MapPlace]] = []
    for place in places.sorted(by: isBefore).map(MapPlace.init) {
        var nearest: Int?
        var nearestDistance = joinDistance
        for (index, group) in groups.enumerated() {
            let distance = group[0].point.distance(to: place.point)
            if distance < nearestDistance {
                nearest = index
                nearestDistance = distance
            }
        }
        if let nearest {
            groups[nearest].append(place)
        } else {
            groups.append([place])
        }
    }
    if level >= closestLevel {
        return pinsApart(groups, worldWidthPt: worldWidthPt)
    }
    return groups.map { group in
        PinGroup(
            members: group.map(\.place.key), lat: group[0].place.lat, lon: group[0].place.lon,
            count: group.reduce(0) { $0 + $1.place.count }, offset: .zero)
    }
}

/// One pin for each place. Groups whose pins would cover each other share one circle.
private func pinsApart(_ groups: [[MapPlace]], worldWidthPt: Double) -> [PinGroup] {
    var circles = groups.map { PinCircle($0, worldWidthPt: worldWidthPt) }
    var index = 0
    while index < circles.count {
        let other = circles.indices.first {
            $0 != index && circles[$0].touches(circles[index], worldWidthPt: worldWidthPt)
        }
        guard let other else {
            index += 1
            continue
        }
        // The larger circle can reach a group already checked, so go on from the merged one.
        let kept = min(index, other)
        let merged = circles.remove(at: max(index, other))
        let places = (circles[kept].places + merged.places).sorted { isBefore($0.place, $1.place) }
        circles[kept] = PinCircle(places, worldWidthPt: worldWidthPt)
        index = kept
    }
    return circles.flatMap { circle in
        let first = circle.places[0].place
        return zip(circle.places, circle.offsets).map { member, offset in
            PinGroup(
                members: [member.place.key], lat: first.lat, lon: first.lon, count: member.place.count,
                offset: offset)
        }
    }
}

/// The lowest level that shows a group's places as more than one pin, to zoom to on a tap.
public func splitLevel(_ members: [PinInput]) -> Double {
    stride(from: 0, to: closestLevel, by: levelStep).first { groupPins(members, level: $0).count > 1 }
        ?? closestLevel
}
