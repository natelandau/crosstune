import CrosstuneCommands
import MapKit
import SwiftUI
import Testing

@testable import CrosstuneUI

struct MapFramingTests {
    private static let theatre = CLLocationCoordinate2D(latitude: 40.6782, longitude: -74.0021)
    private static let barn = CLLocationCoordinate2D(latitude: 36.6612, longitude: -80.9215)
    private static let suva = CLLocationCoordinate2D(latitude: -18.1416, longitude: 178.4419)
    private static let apia = CLLocationCoordinate2D(latitude: -13.8333, longitude: -171.7667)

    private func region(_ lat: Double, _ lon: Double, span: Double) -> MKCoordinateRegion {
        MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: lat, longitude: lon),
            span: MKCoordinateSpan(latitudeDelta: span, longitudeDelta: span))
    }

    /// Pairs on one side of longitude 180, on both sides of it, and nearer across it than not.
    @Test(arguments: [
        (theatre, barn), (suva, apia), (apia, suva),
        (CLLocationCoordinate2D(latitude: 35, longitude: 139), CLLocationCoordinate2D(latitude: 34, longitude: -118)),
    ])
    func framesPlacesTheShortWayAround(a: CLLocationCoordinate2D, b: CLLocationCoordinate2D) {
        let region = MapFraming.region(around: [a, b])
        #expect(MapFraming.contains(region, a))
        #expect(MapFraming.contains(region, b))
        // The long way is more than half of the world.
        #expect(region.span.longitudeDelta < 180)
        #expect(CLLocationCoordinate2DIsValid(region.center))
    }

    /// Two places a street apart, two a town apart, two at one point, and two far north.
    @Test(arguments: [
        (40.6782, 0.0004), (40.6782, 0.05), (40.6782, 0.0), (69.65, 0.01),
    ])
    func aGroupsRegionShowsItsPlacesApart(lat: Double, gap: Double) {
        let members = [
            PinInput(key: "a", lat: lat, lon: -74, count: 3), PinInput(key: "b", lat: lat, lon: -74 + gap, count: 1),
        ]
        let size = CGSize(width: 393, height: 500)
        let region = MapFraming.region(splitting: members, in: size)
        let level = MapFraming.level(of: region, widthPt: size.width)
        #expect(groupPins(members, level: level).count == 2)
        #expect(MapFraming.contains(region, CLLocationCoordinate2D(latitude: lat, longitude: -74 + gap)))
    }

    /// One step in and one step out from a few streets come back to them. A step past the closest or
    /// the widest a map goes stops there, and the next one does nothing.
    @Test func aZoomStepsAboutTheMiddleAndStopsAtTheEnds() throws {
        let size = CGSize(width: 800, height: 900)
        let shown = region(40.6782, -74, span: 0.05)
        let closer = try #require(MapFraming.region(shown, zoomedBy: 1, in: size))
        #expect(closer.center.latitude == shown.center.latitude)
        #expect(closer.span.longitudeDelta < shown.span.longitudeDelta)
        let back = try #require(MapFraming.region(closer, zoomedBy: -1, in: size))
        #expect(abs(back.span.longitudeDelta - shown.span.longitudeDelta) < 1e-9)

        for step in [1.0, -1] {
            var last = shown
            var steps = 0
            while let next = MapFraming.region(last, zoomedBy: step, in: size), steps < 30 {
                last = next
                steps += 1
            }
            #expect(steps < 30)
            #expect(MapFraming.region(last, zoomedBy: -step, in: size) != nil)
        }
        #expect(MapFraming.region(shown, zoomedBy: 1, in: .zero) == nil)
    }

    @Test func reframesOnlyWhenNoPlaceIsInTheRegion() {
        let city = region(40.7, -74, span: 0.5)
        #expect(MapFraming.needsReframe(places: [Self.barn, Self.theatre], in: city) == false)
        #expect(MapFraming.needsReframe(places: [Self.barn, Self.suva], in: city))
        #expect(MapFraming.needsReframe(places: [], in: city) == false)
        #expect(MapFraming.needsReframe(places: [Self.apia], in: region(-15, 179, span: 30)) == false)
    }

    private static let phone = CGSize(width: 393, height: 600)

    /// The goal itself across longitude 180, a higher and a wider map of it, one beside it, and one
    /// farther out.
    @Test(arguments: [
        (40.0, -179.9999, 0.4, 0.5, true), (40, 180, 0.4, 0.9, true), (40, 180, 1.2, 0.5, true),
        (40, 179.9, 0.4, 0.5, false), (40.1, 180, 0.4, 0.5, false), (40, 180, 0.8, 1, false),
    ])
    func aMapIsAtItsGoalOnlyWhereTheMoveEnds(
        lat: Double, lon: Double, lonDelta: Double, latDelta: Double, isThere: Bool
    ) {
        func area(_ lat: Double, _ lon: Double, _ latDelta: Double, _ lonDelta: Double) -> MKCoordinateRegion {
            MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: lat, longitude: lon),
                span: MKCoordinateSpan(latitudeDelta: latDelta, longitudeDelta: lonDelta))
        }
        #expect(MapFraming.isAt(area(40, 180, 0.5, 0.4), shown: area(lat, lon, latDelta, lonDelta)) == isThere)
    }

    /// Taps on the whole map, some of them past the edges the bars cover. A barn is alone at 440,
    /// 370. A hall and a porch share the point 100, 200, so they are drawn over and under it.
    @Test(
        arguments: [
            (CGPoint(x: 440, y: 370), "Barn"), (CGPoint(x: 452, y: 360), "Barn"), (CGPoint(x: 440, y: 340), nil),
            (CGPoint(x: 100, y: 180), "Hall"), (CGPoint(x: 100, y: 220), "Porch"), (CGPoint(x: 300, y: 200), nil),
        ] as [(CGPoint, String?)])
    func aTapFindsThePinDrawnUnderIt(point: CGPoint, name: String?) {
        let edges = EdgeInsets(top: 0, leading: 0, bottom: 80, trailing: 60)
        let size = CGSize(width: 470, height: 400)
        let degreesPerPt = 360 / worldWidthPt(level: closestLevel)
        // The middle of the clear part is at 205, 160. Its pins are on both sides of longitude 180.
        let shown = region(0, 179.9999, span: 410 * degreesPerPt)
        let places = placesOfRecordings(
            [("Barn", 440.0, 370.0), ("Hall", 100, 200), ("Porch", 100, 200)].map { name, x, y in
                PlacedRecording(
                    id: name, placeID: nil, placeName: name, placeLat: (160 - y) * degreesPerPt,
                    placeLon: (179.9999 + (x - 205) * degreesPerPt).remainder(dividingBy: 360), placeAccuracyM: nil)
            }, saved: [])
        let pins = MapPin.pins(places, level: closestLevel)
        #expect(MapFraming.pin(at: point, among: pins, in: shown, clearOf: edges, size: size)?.name == name)
    }

    /// Taps on Apple's mark, over it, and beside it, measured as the map reports them, from the
    /// corner of its clear part. One map has bars over its top, side, and foot, and one has a panel
    /// over its foot.
    @Test(arguments: [
        (EdgeInsets(top: 72, leading: 50, bottom: 80, trailing: 0), 1210.0, 1042.0),
        (EdgeInsets(top: 0, leading: 0, bottom: 406, trailing: 0), 613, 190),
    ])
    func aTapOnApplesMarkIsToldFromOneOnTheMap(edges: EdgeInsets, height: Double, markY: Double) {
        let area = MapFraming.legalLinkArea(in: CGSize(width: 513, height: height), clearOf: edges)
        #expect(area.contains(CGPoint(x: 35, y: markY)))
        #expect(area.contains(CGPoint(x: 84, y: markY)))
        #expect(area.contains(CGPoint(x: 35, y: markY - 60)) == false)
        #expect(area.contains(CGPoint(x: 200, y: markY)) == false)
    }

    /// With no area shown yet, from a view of a country, and from a street.
    @Test(arguments: [nil, 20, 0.004] as [Double?])
    func aPositionShowsWithoutZoomingThePersonOut(shownSpan: Double?) {
        let shown = shownSpan.map { region(Self.barn.latitude, Self.barn.longitude, span: $0) }
        let moved = MapFraming.region(showing: Self.theatre, from: shown, in: Self.phone)
        #expect(MapFraming.contains(moved, Self.theatre))
        if let shownSpan { #expect(moved.span.longitudeDelta <= shownSpan) }
    }

    @Test func aCameraResizedThereAndBackIsAsFarAsItWas() {
        let camera = MapCamera(centerCoordinate: Self.theatre, distance: 5000)
        let turned = CGSize(width: Self.phone.height, height: Self.phone.width)
        let there = MapFraming.camera(camera, movedTo: Self.barn, resizedFrom: Self.phone, to: turned)
        let back = MapFraming.camera(there, movedTo: Self.theatre, resizedFrom: turned, to: Self.phone)
        #expect(abs(back.distance - camera.distance) < 0.01)
    }

    @Test func onlyAPinOutOfViewMovesTheMapAndTheZoomStays() throws {
        let shown = region(Self.theatre.latitude, Self.theatre.longitude, span: 0.02)
        let margins = EdgeInsets(top: 40, leading: 40, bottom: 40, trailing: 40)
        #expect(MapFraming.region(shown, uncovering: shown.center, in: Self.phone, margins: margins) == nil)
        let moved = try #require(
            MapFraming.region(shown, uncovering: Self.barn, in: Self.phone, margins: margins))
        #expect(MapFraming.contains(moved, Self.barn))
        #expect(moved.span.longitudeDelta == shown.span.longitudeDelta)
    }

    @Test func aPinAcrossLongitude180ComesIntoViewTheShortWay() throws {
        let pin = CLLocationCoordinate2D(latitude: 0, longitude: -179.98)
        let moved = try #require(
            MapFraming.region(
                region(0, 179.99, span: 0.02), uncovering: pin, in: Self.phone,
                margins: EdgeInsets(top: 40, leading: 40, bottom: 40, trailing: 40)))
        #expect(MapFraming.contains(moved, pin))
        #expect(CLLocationCoordinate2DIsValid(moved.center))
    }
}

/// What the map keeps as its size and its edges change, by a clock each test sets.
struct MapMotionTests {
    private final class Clock {
        var now = ContinuousClock.now
    }

    private let clock = Clock()
    private let motion: MapMotion
    private let phone = CGSize(width: 400, height: 600)

    init() {
        motion = MapMotion { [clock] in clock.now }
    }

    private func report(lon: Double, byPerson: Bool) -> Bool {
        let center = CLLocationCoordinate2D(latitude: 40, longitude: lon)
        return motion.take(
            MKCoordinateRegion(center: center, span: MKCoordinateSpan(latitudeDelta: 1, longitudeDelta: 1)),
            MapCamera(centerCoordinate: center, distance: 5000), byPerson: byPerson)
    }

    /// A pan between two resizes, or between two bars that take their height in a new view.
    @Test(arguments: [true, false])
    func aPanBetweenTwoChangesIsWhereTheNextOneStarts(isResized: Bool) {
        motion.size = phone
        #expect(report(lon: 10, byPerson: false))
        motion.noteChange(isResized: isResized, isAlone: false)
        clock.now += .seconds(0.3)
        #expect(report(lon: 12, byPerson: true))
        motion.noteChange(isResized: isResized, isAlone: false)
        #expect(motion.turn?.middle.longitude == 12)
    }

    @Test func aLayoutTheMapLeavesDoesNotMoveTheMiddle() {
        motion.size = phone
        #expect(report(lon: 10, byPerson: false))
        motion.noteChange(isResized: true, isAlone: false)
        clock.now += .seconds(0.3)
        #expect(report(lon: 12, byPerson: false) == false)
        motion.noteChange(isResized: true, isAlone: false)
        #expect(motion.turn?.middle.longitude == 10)
    }

    @Test func aReportBeforeTheSizeIsKnownWaitsAndLaterOnesCount() {
        #expect(report(lon: 10, byPerson: false) == false)
        #expect(motion.early?.region.center.longitude == 10)
        motion.size = phone
        #expect(report(lon: 12, byPerson: true))
        #expect(motion.shown?.size == phone)
    }

    @Test func aMapThatLosesItsSizeForAMomentGoesOnFromTheOneItHad() {
        let whole = MapCover(size: phone, edges: EdgeInsets(), openings: 0)
        motion.size = phone
        _ = motion.fit(whole, orFrom: EdgeInsets())
        #expect(report(lon: 10, byPerson: false))

        motion.size = .zero
        #expect(motion.fit(MapCover(size: .zero, edges: EdgeInsets(), openings: 0), orFrom: EdgeInsets()) == nil)
        #expect(report(lon: 0, byPerson: false) == false)

        motion.size = phone
        #expect(motion.fit(whole, orFrom: EdgeInsets()) == whole)
        #expect(motion.shown?.region.center.longitude == 10)
        #expect(report(lon: 12, byPerson: true))
    }
}

struct MapPinTests {
    /// VoiceOver and the keyboard reach the pins in this order.
    @Test func pinsAreInOrderOfTheirRecordings() {
        let places = placesOfRecordings(
            (0..<9).map { index in
                // Four at a hall, then five across two houses near each other.
                let (name, lat) = index < 4 ? ("Hall", 45.0) : index < 7 ? ("House", 40.0) : ("Porch", 40.0001)
                return PlacedRecording(
                    id: "\(index)", placeID: nil, placeName: name, placeLat: lat, placeLon: -74, placeAccuracyM: nil)
            }, saved: [])
        #expect(places.first?.name == "Hall")
        #expect(MapPin.pins(places, level: 8).map(\.count) == [5, 4])
        #expect(MapPin.pins(places, level: closestLevel).map(\.count) == [4, 3, 2])
    }
}
