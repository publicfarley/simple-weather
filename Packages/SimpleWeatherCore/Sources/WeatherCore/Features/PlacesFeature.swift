import Foundation

public struct PlacesEnvironment: Sendable {
    public var loadSavedPlaces: @Sendable () async throws -> [Place]
    public var savePlace: @Sendable (Place) async throws -> Void
    public var deletePlaces: @Sendable ([PlaceID]) async throws -> Void
    /// Display name for a coordinate, or nil when none could be found.
    public var reverseGeocode: @Sendable (Coordinate) async -> String?

    public init(loadSavedPlaces: @escaping @Sendable () async throws -> [Place],
                savePlace: @escaping @Sendable (Place) async throws -> Void,
                deletePlaces: @escaping @Sendable ([PlaceID]) async throws -> Void,
                reverseGeocode: @escaping @Sendable (Coordinate) async -> String?) {
        self.loadSavedPlaces = loadSavedPlaces
        self.savePlace = savePlace
        self.deletePlaces = deletePlaces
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
    }

    public enum Action: Sendable {
        case launched
        case savedLoaded([Place])
        case select(PlaceID)
        case selectCurrent
        case add(PlaceCandidate, id: PlaceID)
        case remove(at: IndexSet)
        case currentCoordinateChanged(Coordinate)
        case currentResolved(name: String?, Coordinate)
    }

    public enum Effect: Equatable, Sendable {
        case loadSaved
        case persistAdd(Place)
        case persistRemove([PlaceID])
        case reverseGeocode(Coordinate)
    }

    public typealias Environment = PlacesEnvironment

    public static func reduce(_ state: State, _ action: Action) -> Reduced<State, Effect> {
        var s = state
        switch action {
        case .launched:
            return Reduced(s, effects: [.loadSaved])

        case let .savedLoaded(places):
            s.saved = places
            return Reduced(s)

        case let .select(id):
            guard id == s.current?.id || s.saved.contains(where: { $0.id == id }) else { return Reduced(s) }
            s.selection = id
            return Reduced(s)

        case .selectCurrent:
            if let current = s.current { s.selection = current.id }
            return Reduced(s)

        case let .add(candidate, id):
            guard !Geo.isDuplicate(candidate.coordinate, in: s.saved.map(\.coordinate)) else { return Reduced(s) }
            let place = Place(id: id, name: candidate.name, coordinate: candidate.coordinate, kind: .saved)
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
            s.current = Place(id: .current, name: name, coordinate: coordinate, kind: .current)
            return Reduced(s, effects: [.reverseGeocode(coordinate)])

        case let .currentResolved(name, coordinate):
            guard let current = s.current, current.coordinate == coordinate, let name else { return Reduced(s) }
            s.current = Place(id: .current, name: name, coordinate: coordinate, kind: .current)
            return Reduced(s)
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
            return [.currentResolved(name: await env.reverseGeocode(coordinate), coordinate)]
        }
    }
}
