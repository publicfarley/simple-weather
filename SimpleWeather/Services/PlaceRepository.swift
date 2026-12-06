import Foundation
import SwiftData
import WeatherCore

/// Owns its own `ModelContext`. `@Model` classes never leave this actor; callers get `Place` values.
@ModelActor
actor PlaceRepository {
    func loadSaved() throws -> [Place] {
        // Older versions persisted the detected location; it is never stored now.
        let legacy = try modelContext.fetch(FetchDescriptor<SavedLocation>(predicate: #Predicate { $0.isCurrentLocation }))
        if !legacy.isEmpty {
            legacy.forEach(modelContext.delete)
            try modelContext.save()
        }
        let rows = try modelContext.fetch(FetchDescriptor<SavedLocation>(predicate: #Predicate { !$0.isCurrentLocation }))
        return rows.compactMap { row in
            Coordinate(latitude: row.latitude, longitude: row.longitude).map {
                Place(id: PlaceID(rawValue: row.id), name: row.name, coordinate: $0, kind: .saved,
                      timeZone: row.timeZoneIdentifier.flatMap(TimeZone.init(identifier:)))
            }
        }
    }

    func add(_ place: Place) throws {
        let row = SavedLocation(
            name: place.name,
            coordinate: .init(latitude: place.coordinate.latitude, longitude: place.coordinate.longitude)
        )
        row.id = place.id.rawValue
        row.timeZoneIdentifier = place.timeZone?.identifier
        modelContext.insert(row)
        try modelContext.save()
    }

    func setTimeZone(_ zone: TimeZone, for id: PlaceID) throws {
        let raw = id.rawValue
        for row in try modelContext.fetch(FetchDescriptor<SavedLocation>(predicate: #Predicate { $0.id == raw })) {
            row.timeZoneIdentifier = zone.identifier
        }
        try modelContext.save()
    }

    func remove(_ ids: [PlaceID]) throws {
        let raw = Set(ids.map(\.rawValue))
        for row in try modelContext.fetch(FetchDescriptor<SavedLocation>()) where raw.contains(row.id) {
            modelContext.delete(row)
        }
        try modelContext.save()
    }

    func loadFix() throws -> CachedFix? {
        guard let row = try modelContext.fetch(FetchDescriptor<CachedLocation>()).first,
              let coordinate = Coordinate(latitude: row.latitude, longitude: row.longitude)
        else { return nil }
        return CachedFix(coordinate: coordinate, cachedAt: row.timestamp)
    }

    func saveFix(_ fix: CachedFix) throws {
        for row in try modelContext.fetch(FetchDescriptor<CachedLocation>()) { modelContext.delete(row) }
        let row = CachedLocation(location: .init(latitude: fix.coordinate.latitude, longitude: fix.coordinate.longitude))
        row.timestamp = fix.cachedAt
        modelContext.insert(row)
        try modelContext.save()
    }
}
