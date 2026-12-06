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
    /// The place's own time zone, for its local time. Nil until known.
    public let timeZone: TimeZone?

    public init(id: PlaceID, name: String, coordinate: Coordinate, kind: Kind, timeZone: TimeZone? = nil) {
        self.id = id
        self.name = name
        self.coordinate = coordinate
        self.kind = kind
        self.timeZone = timeZone
    }

    public func with(name: String? = nil, coordinate: Coordinate? = nil, timeZone: TimeZone?) -> Place {
        Place(id: id, name: name ?? self.name, coordinate: coordinate ?? self.coordinate, kind: kind, timeZone: timeZone)
    }

    public var shortName: String { PlaceName.short(fromDisplay: name) }
}

/// A search result the user may add.
public struct PlaceCandidate: Equatable, Sendable {
    public let name: String
    public let coordinate: Coordinate
    public let timeZone: TimeZone?
    public init(name: String, coordinate: Coordinate, timeZone: TimeZone? = nil) {
        self.name = name
        self.coordinate = coordinate
        self.timeZone = timeZone
    }

    /// Boundary parse of a raw search result: the name is trimmed and must not be blank,
    /// and the coordinate must be valid.
    public init?(name: String, latitude: Double, longitude: Double, timeZone: TimeZone? = nil) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let coordinate = Coordinate(latitude: latitude, longitude: longitude)
        else { return nil }
        self.init(name: trimmed, coordinate: coordinate, timeZone: timeZone)
    }
}

/// The result of looking up a coordinate's address: a display name and, when known, its time zone.
public struct GeocodedPlace: Equatable, Sendable {
    public let name: String?
    public let timeZone: TimeZone?
    public init(name: String?, timeZone: TimeZone?) {
        self.name = name
        self.timeZone = timeZone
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
