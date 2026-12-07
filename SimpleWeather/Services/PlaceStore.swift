import Foundation
import WeatherCore

/// The on-disk format: saved places and the last device fix, in one JSON file. These are
/// persistence types only; callers get `Place` and `CachedFix` values, parsed on the way in.
struct PlacesDocument: Codable, Equatable {
    struct StoredPlace: Codable, Equatable {
        var id: UUID
        var name: String
        var latitude: Double
        var longitude: Double
        /// IANA identifier, e.g. "Asia/Kolkata"; nil until known.
        var timeZoneIdentifier: String?
    }

    struct StoredFix: Codable, Equatable {
        var latitude: Double
        var longitude: Double
        var cachedAt: Date
    }

    var places: [StoredPlace] = []
    var cachedFix: StoredFix?
}

extension PlacesDocument {
    /// Saved places in order. Rows whose coordinate is invalid are dropped.
    var savedPlaces: [Place] {
        places.compactMap { row in
            Coordinate(latitude: row.latitude, longitude: row.longitude).map {
                Place(id: PlaceID(rawValue: row.id), name: row.name, coordinate: $0, kind: .saved,
                      timeZone: row.timeZoneIdentifier.flatMap(TimeZone.init(identifier:)))
            }
        }
    }

    var fix: CachedFix? {
        cachedFix.flatMap { stored in
            Coordinate(latitude: stored.latitude, longitude: stored.longitude)
                .map { CachedFix(coordinate: $0, cachedAt: stored.cachedAt) }
        }
    }

    /// Appends `place`, or replaces the saved place with the same id.
    func adding(_ place: Place) -> PlacesDocument {
        let row = StoredPlace(id: place.id.rawValue, name: place.name, latitude: place.coordinate.latitude,
                              longitude: place.coordinate.longitude, timeZoneIdentifier: place.timeZone?.identifier)
        var next = self
        if let index = next.places.firstIndex(where: { $0.id == row.id }) {
            next.places[index] = row
        } else {
            next.places.append(row)
        }
        return next
    }

    func removing(_ ids: [PlaceID]) -> PlacesDocument {
        let raw = Set(ids.map(\.rawValue))
        var next = self
        next.places.removeAll { raw.contains($0.id) }
        return next
    }

    func settingTimeZone(_ zone: TimeZone, for id: PlaceID) -> PlacesDocument {
        var next = self
        for index in next.places.indices where next.places[index].id == id.rawValue {
            next.places[index].timeZoneIdentifier = zone.identifier
        }
        return next
    }

    func settingFix(_ fix: CachedFix) -> PlacesDocument {
        var next = self
        next.cachedFix = StoredFix(latitude: fix.coordinate.latitude, longitude: fix.coordinate.longitude,
                                   cachedAt: fix.cachedAt)
        return next
    }
}

/// Saved places and the cached fix, kept in one JSON file. The actor is the only reader and
/// writer of that file, so it reads it once and then serves its own copy.
actor PlaceStore {
    /// `Application Support/places.json`.
    static let defaultFileURL = URL.applicationSupportDirectory.appending(path: "places.json")

    private let fileURL: URL
    private var cached: PlacesDocument?

    init(fileURL: URL) {
        self.fileURL = fileURL
    }

    func loadSaved() throws -> [Place] {
        try document().savedPlaces
    }

    func add(_ place: Place) throws {
        try write(document().adding(place))
    }

    func setTimeZone(_ zone: TimeZone, for id: PlaceID) throws {
        try write(document().settingTimeZone(zone, for: id))
    }

    func remove(_ ids: [PlaceID]) throws {
        try write(document().removing(ids))
    }

    func loadFix() throws -> CachedFix? {
        try document().fix
    }

    func saveFix(_ fix: CachedFix) throws {
        try write(document().settingFix(fix))
    }

    /// The current document. A missing file is an empty document; so is one that will not
    /// decode, which the next write then replaces.
    private func document() throws -> PlacesDocument {
        if let cached { return cached }
        let loaded: PlacesDocument
        do {
            let data = try Data(contentsOf: fileURL)
            loaded = (try? JSONDecoder().decode(PlacesDocument.self, from: data)) ?? PlacesDocument()
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            loaded = PlacesDocument()
        }
        cached = loaded
        return loaded
    }

    private func write(_ document: PlacesDocument) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(document)
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try data.write(to: fileURL, options: .atomic)
        cached = document
    }
}
