import Foundation

public enum Geo {
    public static let earthRadiusMeters = 6_371_000.0

    /// Great-circle distance in meters (haversine).
    public static func distanceMeters(_ a: Coordinate, _ b: Coordinate) -> Double {
        let lat1 = a.latitude * .pi / 180, lat2 = b.latitude * .pi / 180
        let dLat = lat2 - lat1
        let dLon = (b.longitude - a.longitude) * .pi / 180
        let h = sin(dLat / 2) * sin(dLat / 2) + cos(lat1) * cos(lat2) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * earthRadiusMeters * asin(min(1, sqrt(h)))
    }

    /// A move counts when it is strictly farther than `threshold` meters (default 1 km).
    public static func isSignificantMove(from old: Coordinate, to new: Coordinate, threshold: Double = 1000) -> Bool {
        distanceMeters(old, new) > threshold
    }

    /// A candidate within `tolerance` meters (default 1 km) of an existing place is a duplicate.
    public static func isDuplicate(_ candidate: Coordinate, in existing: [Coordinate], tolerance: Double = 1000) -> Bool {
        existing.contains { distanceMeters(candidate, $0) <= tolerance }
    }
}
