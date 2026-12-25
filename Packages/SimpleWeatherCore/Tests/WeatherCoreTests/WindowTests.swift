import Foundation
import Testing
@testable import WeatherCore

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
private let minute: TimeInterval = 60

private func uuid(_ n: UInt8) -> UUID { UUID(uuid: (n, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)) }

private func forecast(fetchedAt: Date = t0) throws -> Forecast {
    func temp(_ value: Double) -> Measurement<UnitTemperature> { .init(value: value, unit: .celsius) }
    let current = WeatherSnapshot.Current(
        date: t0, temperature: temp(4), apparentTemperature: temp(1), windSpeed: .init(value: 3, unit: .metersPerSecond),
        windDirection: nil, humidity: 0.6, uvIndex: 1, conditionRaw: "rain", conditionDescription: "Rain",
        symbolName: "cloud.rain", precipitationIntensity: nil, pressure: .init(value: 1012, unit: .hectopascals),
        cloudCover: 1, visibility: .init(value: 20, unit: .kilometers), isDaylight: true)
    return try Forecast(snapshot: WeatherSnapshot(current: current, hourly: [], daily: []), fetchedAt: fetchedAt)
}

/// Ottawa and Paris are saved, and Toronto is where the person is.
private struct World {
    let a = WindowID(rawValue: uuid(1)), b = WindowID(rawValue: uuid(2)), c = WindowID(rawValue: uuid(3))
    let toronto, nearToronto, montreal: Coordinate
    let ottawa, paris: Place

    init() throws {
        toronto = try #require(Coordinate(latitude: 43.65, longitude: -79.38))
        nearToronto = try #require(Coordinate(latitude: 43.651, longitude: -79.38))     // ~110 m
        montreal = try #require(Coordinate(latitude: 45.5, longitude: -73.57))
        ottawa = Place(id: PlaceID(rawValue: uuid(11)), name: "Ottawa, ON, Canada",
                       coordinate: try #require(Coordinate(latitude: 45.42, longitude: -75.69)), kind: .saved, timeZone: .gmt)
        paris = Place(id: PlaceID(rawValue: uuid(12)), name: "Paris, France",
                      coordinate: try #require(Coordinate(latitude: 48.85, longitude: 2.35)), kind: .saved, timeZone: .gmt)
    }

    /// Launched and located, with no window open and no weather fetched.
    func launched() -> AppFeature.State {
        reduceAll(.init(), [.location(.authorizationChanged(.authorized)), .location(.fixReceived(toronto, at: t0)),
                            .places(.currentResolved(GeocodedPlace(name: "Toronto, ON, Canada", timeZone: .gmt), toronto)),
                            .places(.savedLoaded([ottawa, paris]))]).state
    }

    /// Window A on one place and B on another, with fresh weather everywhere.
    func twoWindows(_ first: PlaceID? = nil, _ second: PlaceID? = nil) throws -> AppFeature.State {
        var s = launched()
        for coordinate in [toronto, ottawa.coordinate, paris.coordinate] {
            s.weather.forecasts[coordinate] = .loaded(try forecast())
        }
        return reduceAll(s, [.windowOpened(a, showing: first, at: t0), .windowOpened(b, showing: second, at: t0)]).state
    }
}

private func reduceAll(_ state: AppFeature.State, _ actions: [AppFeature.Action]) -> Reduced<AppFeature.State, AppFeature.Effect> {
    var s = state; var effects: [AppFeature.Effect] = []
    for action in actions { let r = AppFeature.reduce(s, action); s = r.state; effects += r.effects }
    return Reduced(s, effects: effects)
}

extension [AppFeature.Effect] {
    fileprivate var fetches: [Coordinate] { compactMap { if case let .weather(.fetch(c)) = $0 { c } else { nil } } }
    fileprivate var asksForFix: Bool { contains(.location(.requestFix)) }
}

@Suite("Opening and closing windows")
struct WindowLifetimeTests {
    private let world: World
    init() throws { world = try World() }

    @Test("a window opens on My Location and loads its weather, which nothing loaded before")
    func opens() {
        let s = world.launched()
        #expect(s.weather.inFlight.isEmpty)
        let r = AppFeature.reduce(s, .windowOpened(world.a, showing: nil, at: t0))
        #expect(r.state.place(in: world.a)?.kind == .current)
        #expect(r.effects == [.weather(.fetch(world.toronto))])
    }

    @Test("a second window on the same place makes no second fetch, while it loads or while it is fresh")
    func opensOnLoadedPlace() throws {
        let loading = AppFeature.reduce(world.launched(), .windowOpened(world.a, showing: nil, at: t0)).state
        let second = AppFeature.reduce(loading, .windowOpened(world.b, showing: nil, at: t0))
        #expect(second.state.place(in: world.b)?.kind == .current)
        #expect(second.effects.isEmpty)
        let loaded = AppFeature.reduce(loading, .weather(.loaded(world.toronto, try forecast()))).state
        #expect(AppFeature.reduce(loaded, .windowOpened(world.b, showing: nil, at: t0 + minute)).effects.isEmpty)
    }

    @Test("a new window can open on a chosen place, and leaves the first window's place alone")
    func opensOnPlace() {
        let s = AppFeature.reduce(world.launched(), .windowOpened(world.a, showing: nil, at: t0)).state
        let r = AppFeature.reduce(s, .windowOpened(world.b, showing: world.ottawa.id, at: t0))
        #expect(r.state.place(in: world.b) == world.ottawa)
        #expect(r.state.place(in: world.a)?.kind == .current)
        #expect(r.effects == [.weather(.fetch(world.ottawa.coordinate))])
        let current = AppFeature.reduce(s, .windowOpened(world.b, showing: .current, at: t0)).state
        #expect(current.place(in: world.b)?.kind == .current)
    }

    @Test("a window opened on a place that is gone shows My Location")
    func opensOnUnknown() {
        let s = AppFeature.reduce(world.launched(), .windowOpened(world.a, showing: PlaceID(rawValue: uuid(99)), at: t0)).state
        #expect(s.place(in: world.a)?.kind == .current)
    }

    @Test("a window that reports itself again keeps its place and search")
    func opensTwice() throws {
        let s = reduceAll(try world.twoWindows(), [.selected(world.ottawa.id, in: world.a, at: t0),
                                                   .search(.queryChanged("Lisbon"), in: world.a)]).state
        let r = AppFeature.reduce(s, .windowOpened(world.a, showing: nil, at: t0))
        #expect(r.state == s)
        #expect(r.effects.isEmpty)
        #expect(r.state.place(in: world.a) == world.ottawa)
    }

    @Test("a window opened before any place is known shows the first fix, fetched once")
    func opensBeforeFix() {
        let opened = AppFeature.reduce(.init(), .windowOpened(world.a, showing: nil, at: t0))
        #expect(opened.effects.isEmpty)
        #expect(opened.state.place(in: world.a) == nil)
        let r = AppFeature.reduce(opened.state, .location(.fixReceived(world.toronto, at: t0)))
        #expect(r.state.place(in: world.a)?.coordinate == world.toronto)
        #expect(r.effects.fetches == [world.toronto])
    }

    @Test("saved places load before the first fix: the window shows the first one, then moves to My Location")
    func savedThenFix() {
        let opened = AppFeature.reduce(.init(), .windowOpened(world.a, showing: nil, at: t0)).state
        let saved = AppFeature.reduce(opened, .places(.savedLoaded([world.ottawa, world.paris])))
        #expect(saved.state.place(in: world.a) == world.ottawa)
        #expect(saved.effects.fetches == [world.ottawa.coordinate])
        let fixed = AppFeature.reduce(saved.state, .location(.fixReceived(world.toronto, at: t0)))
        #expect(fixed.state.place(in: world.a)?.kind == .current)
        #expect(fixed.effects.fetches == [world.toronto])
    }

    @Test("closing a window drops its state and nothing else")
    func closes() throws {
        let s = try world.twoWindows(world.ottawa.id, world.paris.id)
        let r = AppFeature.reduce(s, .windowClosed(world.a))
        var expected = s
        expected.windows[world.a] = nil
        #expect(r.state == expected)
        #expect(r.state.place(in: world.b) == world.paris)
        #expect(r.effects.isEmpty)
    }

    @Test("actions for a window that isn't open do nothing", arguments: 0..<6)
    func notOpen(index: Int) throws {
        let s = try world.twoWindows(), closed = world.c
        let actions: [AppFeature.Action] = [
            .selected(world.ottawa.id, in: closed, at: t0 + minute), .useCurrentLocationTapped(in: closed, at: t0 + minute),
            .refreshRequested(in: closed, at: t0 + minute), .scenePhaseBecameActive(in: closed, at: t0 + minute),
            .search(.queryChanged("Lisbon"), in: closed), .windowClosed(closed),
        ]
        let r = AppFeature.reduce(s, actions[index])
        #expect(r.state == s)
        #expect(r.effects.isEmpty)
    }

    @Test("a window that isn't open has nothing to show")
    func nothingToShow() throws {
        let s = try world.twoWindows()
        #expect(s.place(in: world.c) == nil)
        #expect(ScreenState.render(app: s, window: world.c, now: t0, calendar: .current) == .empty)
        #expect(!s.isLoadingWeather(in: world.c))
        #expect(s.backgroundWeather(in: world.c) == nil)
    }
}

@Suite("Places in windows")
struct WindowPlaceTests {
    private let world: World
    init() throws { world = try World() }

    @Test("selecting in one window does not change the other")
    func selecting() {
        let s = reduceAll(world.launched(), [.windowOpened(world.a, showing: nil, at: t0),
                                             .windowOpened(world.b, showing: nil, at: t0)]).state
        let r = AppFeature.reduce(s, .selected(world.ottawa.id, in: world.a, at: t0))
        #expect(r.state.place(in: world.a) == world.ottawa)
        #expect(r.state.place(in: world.b)?.kind == .current)
        #expect(r.effects == [.weather(.fetch(world.ottawa.coordinate))])
    }

    @Test("selecting an unknown place changes nothing")
    func selectingUnknown() throws {
        let s = try world.twoWindows(world.ottawa.id)
        let r = AppFeature.reduce(s, .selected(PlaceID(rawValue: uuid(99)), in: world.a, at: t0))
        #expect(r.state == s)
        #expect(r.effects.isEmpty)
    }

    @Test("My Location moves only its own window, and asks for a fix")
    func myLocation() throws {
        let r = AppFeature.reduce(try world.twoWindows(world.ottawa.id, world.paris.id),
                                  .useCurrentLocationTapped(in: world.a, at: t0))
        #expect(r.state.place(in: world.a)?.kind == .current)
        #expect(r.state.place(in: world.b) == world.paris)
        #expect(r.effects.asksForFix)
    }

    @Test("My Location keeps the place while the location is unknown")
    func myLocationUnknown() {
        let s = reduceAll(.init(), [.places(.savedLoaded([world.ottawa, world.paris])),
                                    .windowOpened(world.a, showing: world.paris.id, at: t0)]).state
        #expect(AppFeature.reduce(s, .useCurrentLocationTapped(in: world.a, at: t0)).state.place(in: world.a) == world.paris)
    }

    @Test("two windows on one place make one fetch")
    func oneFetch() {
        let s = reduceAll(world.launched(), [.windowOpened(world.a, showing: nil, at: t0),
                                             .windowOpened(world.b, showing: nil, at: t0)]).state
        let r = reduceAll(s, [.selected(world.paris.id, in: world.a, at: t0), .selected(world.paris.id, in: world.b, at: t0)])
        #expect(r.effects == [.weather(.fetch(world.paris.coordinate))])
    }

    @Test("a real move takes every window on My Location along, with one fetch")
    func moving() throws {
        let s = AppFeature.reduce(try world.twoWindows(nil, .current),
                                  .windowOpened(world.c, showing: world.ottawa.id, at: t0)).state
        let r = AppFeature.reduce(s, .location(.fixReceived(world.montreal, at: t0)))
        #expect(r.state.place(in: world.a)?.coordinate == world.montreal)
        #expect(r.state.place(in: world.b)?.coordinate == world.montreal)
        #expect(r.state.place(in: world.c) == world.ottawa)
        #expect(r.effects.fetches == [world.montreal])
    }

    @Test("removing a place resets only the windows that show it")
    func removing() throws {
        let s = AppFeature.reduce(try world.twoWindows(world.ottawa.id, world.paris.id),
                                  .places(.remove(at: IndexSet(integer: 0)))).state
        #expect(s.place(in: world.a)?.kind == .current)
        #expect(s.windows[world.a]?.selection == nil)
        #expect(s.place(in: world.b) == world.paris)
    }

    @Test("removing the place on screen with no location shows the first place left, and loads it")
    func removingWithoutLocation() {
        let s = reduceAll(.init(), [.places(.savedLoaded([world.ottawa, world.paris])),
                                    .windowOpened(world.a, showing: world.ottawa.id, at: t0)]).state
        let r = AppFeature.reduce(s, .places(.remove(at: IndexSet(integer: 0))))
        #expect(r.state.place(in: world.a) == world.paris)
        #expect(r.effects.fetches == [world.paris.coordinate])
    }

    @Test("coordinates start with the places on screen, in window order however they were opened", arguments: [false, true])
    func coordinates(reversed: Bool) {
        let openings: [AppFeature.Action] = [.windowOpened(world.a, showing: world.paris.id, at: t0),
                                             .windowOpened(world.b, showing: world.ottawa.id, at: t0)]
        let s = reduceAll(world.launched(), reversed ? openings.reversed() : openings).state
        #expect(s.coordinates == [world.paris.coordinate, world.ottawa.coordinate, world.toronto])
        #expect(world.launched().coordinates == [world.toronto, world.ottawa.coordinate, world.paris.coordinate])
        #expect(AppFeature.State().coordinates.isEmpty)
    }

    @Test("what a window shows follows its own place")
    func showing() throws {
        var s = try world.twoWindows(world.ottawa.id, world.paris.id)
        s.weather.forecasts[world.paris.coordinate] = nil
        s = AppFeature.reduce(s, .refreshRequested(in: world.b, at: t0)).state
        func render(_ window: WindowID) -> ScreenState { .render(app: s, window: window, now: t0, calendar: .current) }
        guard case .showing = render(world.a) else { Issue.record("expected a forecast in A"); return }
        #expect(render(world.b) == .loading)
        #expect(!s.isLoadingWeather(in: world.a))
        #expect(s.isLoadingWeather(in: world.b))
        #expect(s.backgroundWeather(in: world.a) == (try forecast().current.scene))
        #expect(s.backgroundWeather(in: world.b) == nil)
    }
}

@Suite("Returning and refreshing")
struct WindowRefreshTests {
    private let world: World
    init() throws { world = try World() }

    @Test("returning keeps the place and fetches only its weather, and only when stale", arguments: [(29.0, false), (31.0, true)])
    func returning(minutes: Double, fetches: Bool) throws {
        let s = try world.twoWindows(world.ottawa.id, world.paris.id)
        let r = AppFeature.reduce(s, .scenePhaseBecameActive(in: world.a, at: t0 + minutes * minute))
        #expect(r.state.place(in: world.a) == world.ottawa)
        #expect(r.effects.fetches == (fetches ? [world.ottawa.coordinate] : []))
        #expect(r.effects.asksForFix)
    }

    @Test("returning to My Location with a slightly different fix keeps the fresh forecast")
    func returningNearby() throws {
        let r = reduceAll(try world.twoWindows(), [.scenePhaseBecameActive(in: world.a, at: t0 + minute),
                                                   .location(.fixReceived(world.nearToronto, at: t0 + minute))])
        #expect(r.effects.fetches.isEmpty)
        guard case .showing = ScreenState.render(app: r.state, window: world.a, now: t0 + minute, calendar: .current)
        else { Issue.record("expected the forecast to stay"); return }
    }

    @Test("returning somewhere else fetches the new location")
    func returningElsewhere() throws {
        let r = reduceAll(try world.twoWindows(), [.scenePhaseBecameActive(in: world.a, at: t0 + minute),
                                                   .location(.fixReceived(world.montreal, at: t0 + minute))])
        #expect(r.effects.fetches == [world.montreal])
    }

    @Test("a refresh fetches fresh weather again, for its own window only")
    func refreshing() throws {
        let r = AppFeature.reduce(try world.twoWindows(world.ottawa.id, world.paris.id),
                                  .refreshRequested(in: world.a, at: t0 + minute))
        #expect(r.effects.fetches == [world.ottawa.coordinate])
        #expect(r.effects.asksForFix)
    }

    @Test("a nearby fix looks the current place up again only while its name or time zone is missing")
    func lookupRetry() throws {
        let unnamed = reduceAll(.init(), [.location(.fixReceived(world.toronto, at: t0)),
                                          .places(.currentResolved(nil, world.toronto))]).state
        let fix = AppFeature.Action.location(.fixReceived(world.nearToronto, at: t0 + minute))
        let retry = AppFeature.reduce(unnamed, fix)
        #expect(retry.effects.contains(.places(.reverseGeocode(world.toronto))))
        #expect(retry.effects.fetches.isEmpty)
        #expect(AppFeature.reduce(world.launched(), fix).effects == [.location(.persistFix(world.toronto, at: t0 + minute))])
    }
}

@Suite("Search in windows")
struct WindowSearchTests {
    private let world: World
    init() throws { world = try World() }

    private func candidate() throws -> PlaceCandidate {
        PlaceCandidate(name: "Lisbon, Portugal", coordinate: try #require(Coordinate(latitude: 38.72, longitude: -9.14)))
    }

    private func searching() throws -> Reduced<AppFeature.State, AppFeature.Effect> {
        reduceAll(try world.twoWindows(), [.search(.queryChanged("Lisbon"), in: world.a), .search(.submitted, in: world.a)])
    }

    @Test("search text and results stay in their window")
    func separate() throws {
        let r = try searching()
        #expect(r.effects == [.search(.search("Lisbon"), in: world.a)])
        #expect(r.state.windows[world.b]?.search == .init())
        let done = AppFeature.reduce(r.state, .search(.resultsLoaded(query: "Lisbon", [try candidate()]), in: world.a)).state
        #expect(done.windows[world.a]?.search.results == [try candidate()])
        #expect(done.windows[world.b]?.search == .init())
    }

    @Test("a reply for a closed window is dropped")
    func lateReply() throws {
        let closed = AppFeature.reduce(try searching().state, .windowClosed(world.a)).state
        let r = AppFeature.reduce(closed, .search(.resultsLoaded(query: "Lisbon", [try candidate()]), in: world.a))
        #expect(r.state == closed)
    }

    @Test("the reply goes back to the window that searched")
    func replyWindow() async throws {
        let found = try candidate()
        let env = AppEnvironment(
            weather: WeatherEnvironment(client: WeatherClient { _ in throw WeatherFetchError.offline }, now: { t0 }),
            location: LocationEnvironment(now: { t0 }, requestAuthorization: {}, requestFix: {}, loadCachedFix: { nil },
                                          saveFix: { _ in }, sleep: { _ in }),
            places: PlacesEnvironment(loadSavedPlaces: { [] }, savePlace: { _ in }, deletePlaces: { _ in },
                                      saveTimeZone: { _, _ in }, reverseGeocode: { _ in nil }),
            search: SearchEnvironment(search: { _ in [found] }))
        let out = await AppFeature.perform(.search(.search("Lisbon"), in: world.a), env)
        guard case let .search(.resultsLoaded(query, results), window)? = out.first, out.count == 1
        else { Issue.record("expected results, got \(out)"); return }
        #expect(query == "Lisbon" && results == [found] && window == world.a)
    }

    @Test("adding a place saves it and clears that window's search only")
    func adding() throws {
        let s = AppFeature.reduce(try searching().state, .search(.queryChanged("Rome"), in: world.b)).state
        let id = PlaceID(rawValue: uuid(13))
        let r = AppFeature.reduce(s, .addPlace(try candidate(), id: id, in: world.a))
        #expect(r.state.places.saved.map(\.id) == [world.ottawa.id, world.paris.id, id])
        #expect(r.state.windows[world.a]?.search == .init())
        #expect(r.state.windows[world.b]?.search.query == "Rome")
        #expect(r.state.place(in: world.a)?.kind == .current)
        #expect(r.state.place(in: world.b)?.kind == .current)
    }

    @Test("a place added from a window that has closed is still saved, and the window stays closed")
    func addingAfterClose() throws {
        let s = try world.twoWindows()
        let r = AppFeature.reduce(s, .addPlace(try candidate(), id: PlaceID(rawValue: uuid(13)), in: world.c))
        #expect(r.state.places.saved.count == 3)
        #expect(r.state.windows == s.windows)
    }
}
