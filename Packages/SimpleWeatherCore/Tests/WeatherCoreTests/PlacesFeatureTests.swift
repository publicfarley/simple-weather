import Foundation
import Testing
@testable import WeatherCore


private func saved(_ n: Int, _ name: String, _ c: Coordinate) -> Place {
    Place(id: PlaceID(rawValue: UUID(uuid: (UInt8(n), 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))), name: name, coordinate: c, kind: .saved)
}

@Suite("PlacesFeature")
struct PlacesFeatureTests {
    private let toronto, nearToronto, ottawa, paris: Coordinate

    init() throws {
        toronto = try #require(Coordinate(latitude: 43.65, longitude: -79.38))
        nearToronto = try #require(Coordinate(latitude: 43.655, longitude: -79.38))   // ~550 m
        ottawa = try #require(Coordinate(latitude: 45.42, longitude: -75.69))
        paris = try #require(Coordinate(latitude: 48.85, longitude: 2.35))
    }

    @Test("launch loads saved places")
    func launch() {
        #expect(PlacesFeature.reduce(.init(), .launched).effects == [.loadSaved])
    }

    @Test("a choice gives its place; no choice or an unknown one gives the current place, then the first saved")
    func placeForSelection() {
        let a = saved(1, "Ottawa", ottawa), b = saved(2, "Paris", paris), unknown = saved(3, "", toronto).id
        #expect(PlacesFeature.State().place(for: nil) == nil)
        var s = PlacesFeature.State(saved: [a, b])
        #expect(s.place(for: b.id) == b)
        #expect(s.place(for: nil) == a)
        #expect(s.place(for: .current) == a)
        s = PlacesFeature.reduce(s, .currentCoordinateChanged(toronto)).state
        #expect(s.place(for: b.id) == b)
        #expect(s.place(for: .current)?.kind == .current)
        #expect(s.place(for: nil)?.kind == .current)
        #expect(s.place(for: unknown)?.kind == .current)
    }

    @Test("a new current coordinate shows at once and asks for a name")
    func currentCoordinate() {
        let r = PlacesFeature.reduce(.init(), .currentCoordinateChanged(toronto))
        #expect(r.state.current?.name == "Current Location")
        #expect(r.state.current?.coordinate == toronto)
        #expect(r.effects == [.reverseGeocode(toronto)])
    }

    @Test("a resolved name applies; a stale one is dropped")
    func currentResolved() {
        var s = PlacesFeature.reduce(.init(), .currentCoordinateChanged(toronto)).state
        s = PlacesFeature.reduce(s, .currentResolved(GeocodedPlace(name: "Paris, France", timeZone: nil), paris)).state
        #expect(s.current?.name == "Current Location")
        s = PlacesFeature.reduce(s, .currentResolved(GeocodedPlace(name: "Toronto, ON, Canada", timeZone: nil), toronto)).state
        #expect(s.current?.name == "Toronto, ON, Canada")
    }

    @Test("a failed lookup keeps the existing name")
    func currentResolvedNil() {
        var s = PlacesFeature.reduce(.init(), .currentCoordinateChanged(toronto)).state
        s = PlacesFeature.reduce(s, .currentResolved(nil, toronto)).state
        #expect(s.current?.name == "Current Location")
    }

    @Test("the name survives a small move")
    func nameSurvivesMove() {
        var s = PlacesFeature.reduce(.init(), .currentCoordinateChanged(toronto)).state
        s = PlacesFeature.reduce(s, .currentResolved(GeocodedPlace(name: "Toronto, ON, Canada", timeZone: nil), toronto)).state
        s = PlacesFeature.reduce(s, .currentCoordinateChanged(nearToronto)).state
        #expect(s.current?.name == "Toronto, ON, Canada")
    }

    @Test("after a move, a failed or partial lookup is tried again until the new place has its own name and time zone",
          arguments: [nil, GeocodedPlace(name: nil, timeZone: .gmt), GeocodedPlace(name: "Paris, France", timeZone: nil)])
    func lookupRetriedAfterMove(incomplete: GeocodedPlace?) throws {
        let eastern = try #require(TimeZone(identifier: "America/Toronto")), central = try #require(TimeZone(identifier: "Europe/Paris"))
        var s = PlacesFeature.reduce(.init(), .currentCoordinateChanged(toronto)).state
        s = PlacesFeature.reduce(s, .currentResolved(GeocodedPlace(name: "Toronto, ON, Canada", timeZone: eastern), toronto)).state
        #expect(PlacesFeature.reduce(s, .currentCoordinateConfirmed).effects.isEmpty)

        s = PlacesFeature.reduce(s, .currentCoordinateChanged(paris)).state
        s = PlacesFeature.reduce(s, .currentResolved(incomplete, paris)).state
        #expect(PlacesFeature.reduce(s, .currentCoordinateConfirmed).effects == [.reverseGeocode(paris)])

        s = PlacesFeature.reduce(s, .currentResolved(GeocodedPlace(name: "Paris, France", timeZone: central), paris)).state
        #expect(s.current?.name == "Paris, France")
        #expect(s.current?.timeZone == central)
        #expect(PlacesFeature.reduce(s, .currentCoordinateConfirmed).effects.isEmpty)
    }

    @Test("add persists a new place")
    func add() {
        let id = PlaceID(rawValue: UUID())
        let r = PlacesFeature.reduce(.init(), .add(PlaceCandidate(name: "Paris, France", coordinate: paris), id: id))
        #expect(r.state.saved.map(\.name) == ["Paris, France"])
        #expect(r.state.saved.first?.kind == .saved)
        #expect(r.effects == [.persistAdd(r.state.saved[0])])
    }

    @Test("a place within 1 km of a saved one is a duplicate; 1.1 km away is not", arguments: [
        (0.0, true), (0.005, true), (0.012, false),
    ])
    func duplicates(dLat: Double, isDuplicate: Bool) throws {
        let base = saved(1, "Toronto", toronto)
        let s = PlacesFeature.State(saved: [base])
        let c = try #require(Coordinate(latitude: toronto.latitude + dLat, longitude: toronto.longitude))
        let r = PlacesFeature.reduce(s, .add(PlaceCandidate(name: "x", coordinate: c), id: PlaceID(rawValue: UUID())))
        #expect((r.state.saved.count == 1) == isDuplicate)
        #expect(r.effects.isEmpty == isDuplicate)
    }

    @Test("remove deletes by offset and persists the ids")
    func remove() {
        let a = saved(1, "A", ottawa), b = saved(2, "B", paris), c = saved(3, "C", toronto)
        let r = PlacesFeature.reduce(.init(saved: [a, b, c]), .remove(at: IndexSet([0, 2])))
        #expect(r.state.saved == [b])
        #expect(r.effects == [.persistRemove([a.id, c.id])])
    }
}

@Suite("PlacesFeature effects")
struct PlacesFeatureEffectTests {
    private let toronto: Coordinate

    init() throws {
        toronto = try #require(Coordinate(latitude: 43.65, longitude: -79.38))
    }

    private func env(load: @escaping @Sendable () async throws -> [Place] = { [] },
                     geocode: @escaping @Sendable (Coordinate) async -> GeocodedPlace? = { _ in nil }) -> PlacesEnvironment {
        PlacesEnvironment(loadSavedPlaces: load, savePlace: { _ in }, deletePlaces: { _ in }, saveTimeZone: { _, _ in },
                          reverseGeocode: geocode)
    }

    @Test("load failure becomes an empty list")
    func loadFailure() async {
        struct Boom: Error {}
        let out = await PlacesFeature.perform(.loadSaved, env(load: { throw Boom() }))
        guard case let .savedLoaded(places)? = out.first else { Issue.record("expected savedLoaded"); return }
        #expect(places.isEmpty)
    }

    @Test("geocode result is tagged with its coordinate")
    func geocode() async {
        let out = await PlacesFeature.perform(.reverseGeocode(toronto), env(geocode: { _ in GeocodedPlace(name: "Toronto, ON, Canada", timeZone: nil) }))
        guard case let .currentResolved(geocoded, c)? = out.first else { Issue.record("expected resolved"); return }
        #expect(geocoded?.name == "Toronto, ON, Canada" && c == toronto)
    }
}
