import CrosstuneStore
import Foundation

/// The limits and the distance that places are found and matched by, the same on every client.
public enum PlaceDistances {
    /// How far from a recording the editor looks for places near it.
    public static let nearbyRadiusM = 150.0
    /// The most places the editor lists as near a recording.
    public static let nearbyLimit = 7
    /// How close a saved location sits to count as the same spot.
    public static let matchRadiusM = 30.0
    /// The loosest fix that is precise enough to name or match a spot.
    static let preciseAccuracyM = 50
    private static let earthRadiusM = 6_371_008.8

    /// Great-circle distance in meters, by the web client's haversine formula. Core Location's
    /// distance differs from it, so the clients would disagree about points near a limit.
    public static func meters(_ from: Coordinate, _ toLat: Double, _ toLon: Double) -> Double {
        let radians = Double.pi / 180
        let latitudeSine = sin((toLat - from.lat) * radians / 2)
        let longitudeSine = sin((toLon - from.lon) * radians / 2)
        let haversine =
            latitudeSine * latitudeSine
            + cos(from.lat * radians) * cos(toLat * radians) * longitudeSine * longitudeSine
        return 2 * earthRadiusM * asin(min(1, haversine.squareRoot()))
    }

    /// Whether a point with `accuracyM` is precise: a fix of at most 50 m, or a point with no
    /// accuracy, as a file location and a pick have.
    public static func isPrecise(accuracyM: Int?) -> Bool {
        accuracyM.map { $0 <= preciseAccuracyM } ?? true
    }
}
