import Foundation

public struct PlaceID: Hashable, Sendable {
    public let rawValue: UUID
    public init(rawValue: UUID) { self.rawValue = rawValue }
    /// The detected location has one fixed id; it is never persisted.
    public static let current = PlaceID(rawValue: UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1)))
}

/// A place the app can show weather for. `name` is the joined display name.
public struct Place: Identifiable, Hashable, Sendable {
    public enum Kind: Hashable, Sendable { case current, saved }
    public let id: PlaceID
    public let name: String
    public let coordinate: Coordinate
    public let kind: Kind

    public init(id: PlaceID, name: String, coordinate: Coordinate, kind: Kind) {
        self.id = id
        self.name = name
        self.coordinate = coordinate
        self.kind = kind
    }

    public var shortName: String { PlaceName.short(fromDisplay: name) }
}

/// A search result the user may add. Phase 5 adds boundary validation of raw results.
public struct PlaceCandidate: Equatable, Sendable {
    public let name: String
    public let coordinate: Coordinate
    public init(name: String, coordinate: Coordinate) {
        self.name = name
        self.coordinate = coordinate
    }
}

/// The last device fix, as persisted.
public struct CachedFix: Equatable, Sendable {
    public let coordinate: Coordinate
    public let cachedAt: Date
    public init(coordinate: Coordinate, cachedAt: Date) {
        self.coordinate = coordinate
        self.cachedAt = cachedAt
    }
}
