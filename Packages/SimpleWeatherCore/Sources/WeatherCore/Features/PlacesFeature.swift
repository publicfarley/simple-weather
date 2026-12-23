import Foundation

public struct PlacesEnvironment: Sendable {
    public var loadSavedPlaces: @Sendable () async throws -> [Place]
    public var savePlace: @Sendable (Place) async throws -> Void
    public var deletePlaces: @Sendable ([PlaceID]) async throws -> Void
    public var saveTimeZone: @Sendable (PlaceID, TimeZone) async throws -> Void
    /// Name and time zone for a coordinate, or nil when nothing could be found.
    public var reverseGeocode: @Sendable (Coordinate) async -> GeocodedPlace?

    public init(loadSavedPlaces: @escaping @Sendable () async throws -> [Place],
                savePlace: @escaping @Sendable (Place) async throws -> Void,
                deletePlaces: @escaping @Sendable ([PlaceID]) async throws -> Void,
                saveTimeZone: @escaping @Sendable (PlaceID, TimeZone) async throws -> Void,
                reverseGeocode: @escaping @Sendable (Coordinate) async -> GeocodedPlace?) {
        self.loadSavedPlaces = loadSavedPlaces
        self.savePlace = savePlace
        self.deletePlaces = deletePlaces
        self.saveTimeZone = saveTimeZone
        self.reverseGeocode = reverseGeocode
    }
}

/// Saved places, the detected current place, and which one is selected.
public enum PlacesFeature: Feature {
    public static let unnamedCurrent = "Current Location"

    public struct State: Equatable, Sendable {
        public var saved: [Place]
        public var current: Place?
        public var selection: PlaceID?

        public init(saved: [Place] = [], current: Place? = nil, selection: PlaceID? = nil) {
            self.saved = saved
            self.current = current
            self.selection = selection
        }

        /// The chosen place; with no choice, the current place wins, then the first saved one.
        public var selected: Place? {
            if let id = selection, let place = ([current].compactMap { $0 } + saved).first(where: { $0.id == id }) {
                return place
            }
            return current ?? saved.first
        }

        /// Every place's coordinate, the selected one first.
        public var coordinates: [Coordinate] {
            var seen = Set<Coordinate>()
            return ([selected, current].compactMap { $0 } + saved).map(\.coordinate).filter { seen.insert($0).inserted }
        }
    }

    public enum Action: Sendable {
        case launched
        case savedLoaded([Place])
        case select(PlaceID)
        case selectCurrent
        case add(PlaceCandidate, id: PlaceID)
        case remove(at: IndexSet)
        case currentCoordinateChanged(Coordinate)
        case currentResolved(GeocodedPlace?, Coordinate)
        case timeZoneResolved(PlaceID, TimeZone?)
    }

    public enum Effect: Equatable, Sendable {
        case loadSaved
        case persistAdd(Place)
        case persistRemove([PlaceID])
        case reverseGeocode(Coordinate)
        /// A saved place from before time zones were stored needs one.
        case lookUpTimeZone(PlaceID, Coordinate)
        case persistTimeZone(PlaceID, TimeZone)
    }

    public typealias Environment = PlacesEnvironment

    public static func reduce(_ state: State, _ action: Action) -> Reduced<State, Effect> {
        var s = state
        switch action {
        case .launched:
            return Reduced(s, effects: [.loadSaved])

        case let .savedLoaded(places):
            s.saved = places
            return Reduced(s, effects: places.filter { $0.timeZone == nil }.map { .lookUpTimeZone($0.id, $0.coordinate) })

        case let .select(id):
            guard id == s.current?.id || s.saved.contains(where: { $0.id == id }) else { return Reduced(s) }
            s.selection = id
            return Reduced(s)

        case .selectCurrent:
            if let current = s.current { s.selection = current.id }
            return Reduced(s)

        case let .add(candidate, id):
            guard !Geo.isDuplicate(candidate.coordinate, in: s.saved.map(\.coordinate)) else { return Reduced(s) }
            let place = Place(id: id, name: candidate.name, coordinate: candidate.coordinate, kind: .saved,
                              timeZone: candidate.timeZone)
            s.saved.append(place)
            return Reduced(s, effects: [.persistAdd(place)])

        case let .remove(offsets):
            let removed = s.saved.enumerated().filter { offsets.contains($0.offset) }.map(\.element)
            guard !removed.isEmpty else { return Reduced(s) }
            s.saved = s.saved.enumerated().filter { !offsets.contains($0.offset) }.map(\.element)
            if let selection = s.selection, removed.contains(where: { $0.id == selection }) { s.selection = nil }
            return Reduced(s, effects: [.persistRemove(removed.map(\.id))])

        case let .currentCoordinateChanged(coordinate):
            let name = s.current?.name ?? unnamedCurrent
            s.current = Place(id: .current, name: name, coordinate: coordinate, kind: .current,
                              timeZone: s.current?.timeZone)
            return Reduced(s, effects: [.reverseGeocode(coordinate)])

        case let .currentResolved(geocoded, coordinate):
            guard let current = s.current, current.coordinate == coordinate, let geocoded,
                  geocoded.name != nil || geocoded.timeZone != nil
            else { return Reduced(s) }
            s.current = current.with(name: geocoded.name, timeZone: geocoded.timeZone ?? current.timeZone)
            return Reduced(s)

        case let .timeZoneResolved(id, zone):
            guard let zone, let index = s.saved.firstIndex(where: { $0.id == id }) else { return Reduced(s) }
            s.saved[index] = s.saved[index].with(timeZone: zone)
            return Reduced(s, effects: [.persistTimeZone(id, zone)])
        }
    }

    public static func perform(_ effect: Effect, _ env: Environment) async -> [Action] {
        switch effect {
        case .loadSaved:
            return [.savedLoaded((try? await env.loadSavedPlaces()) ?? [])]
        case let .persistAdd(place):
            try? await env.savePlace(place)
            return []
        case let .persistRemove(ids):
            try? await env.deletePlaces(ids)
            return []
        case let .reverseGeocode(coordinate):
            return [.currentResolved(await env.reverseGeocode(coordinate), coordinate)]
        case let .lookUpTimeZone(id, coordinate):
            return [.timeZoneResolved(id, await env.reverseGeocode(coordinate)?.timeZone)]
        case let .persistTimeZone(id, zone):
            try? await env.saveTimeZone(id, zone)
            return []
        }
    }
}
