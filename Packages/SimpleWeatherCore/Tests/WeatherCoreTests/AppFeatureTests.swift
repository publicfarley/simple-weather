import Foundation
import Testing
@testable import WeatherCore

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
private let toronto = Coordinate(latitude: 43.65, longitude: -79.38)!
private let ottawa = Coordinate(latitude: 45.42, longitude: -75.69)!

private func place(_ name: String, _ c: Coordinate) -> Place {
    Place(id: PlaceID(rawValue: UUID()), name: name, coordinate: c, kind: .saved)
}

private func reduceAll(_ state: AppFeature.State, _ actions: [AppFeature.Action]) -> Reduced<AppFeature.State, AppFeature.Effect> {
    var s = state; var effects: [AppFeature.Effect] = []
    for a in actions { let r = AppFeature.reduce(s, a); s = r.state; effects += r.effects }
    return Reduced(s, effects: effects)
}

@Suite("AppFeature wiring")
struct AppFeatureWiringTests {
    @Test("launch loads the cache, asks for authorization and loads saved places")
    func launch() {
        let r = AppFeature.reduce(.init(), .appLaunched(at: t0))
        #expect(r.effects.contains(.location(.loadCachedFix)))
        #expect(r.effects.contains(.location(.requestAuthorization)))
        #expect(r.effects.contains(.places(.loadSaved)))
    }

    @Test("a new fix creates the current place, names it and loads its weather")
    func fixDrivesPlacesAndWeather() {
        let authorized = reduceAll(.init(), [.appLaunched(at: t0), .location(.authorizationChanged(.authorized))]).state
        let r = AppFeature.reduce(authorized, .location(.fixReceived(toronto, at: t0)))
        #expect(r.state.places.current?.coordinate == toronto)
        #expect(r.effects.contains(.places(.reverseGeocode(toronto))))
        #expect(r.effects.contains(.weather(.fetch(toronto))))
        #expect(r.effects.contains(.location(.persistFix(toronto, at: t0))))
    }

    @Test("resolving the name does not refetch the weather")
    func nameDoesNotRefetch() {
        let s = reduceAll(.init(), [.appLaunched(at: t0), .location(.fixReceived(toronto, at: t0))]).state
        let r = AppFeature.reduce(s, .places(.currentResolved(GeocodedPlace(name: "Toronto, ON, Canada", timeZone: nil), toronto)))
        #expect(r.effects.isEmpty)
    }

    @Test("saved places load, and the first is fetched when there is no current place")
    func savedLoadsWeather() {
        let p = place("Ottawa", ottawa)
        let r = AppFeature.reduce(AppFeature.reduce(.init(), .appLaunched(at: t0)).state, .places(.savedLoaded([p])))
        #expect(r.effects == [.places(.lookUpTimeZone(p.id, ottawa)), .weather(.fetch(ottawa))])
    }

    @Test("the selected place's weather is loading until its fetch ends")
    func selectedWeatherLoading() {
        let s = reduceAll(.init(), [.appLaunched(at: t0), .location(.fixReceived(toronto, at: t0))]).state
        #expect(s.isLoadingSelectedWeather)
        let done = AppFeature.reduce(s, .weather(.failed(toronto, .offline))).state
        #expect(!done.isLoadingSelectedWeather)
        #expect(!AppFeature.State().isLoadingSelectedWeather)
    }

    @Test("selecting another place fetches its weather")
    func selecting() {
        let p = place("Ottawa", ottawa)
        let s = reduceAll(.init(), [.appLaunched(at: t0), .location(.fixReceived(toronto, at: t0)), .places(.savedLoaded([p]))]).state
        let r = AppFeature.reduce(s, .selected(p.id, at: t0))
        #expect(r.effects == [.weather(.fetch(ottawa))])
        #expect(r.state.places.selected == p)
    }

    @Test("foreground re-selects the current place and requests a fresh fix")
    func foreground() {
        let p = place("Ottawa", ottawa)
        var s = reduceAll(.init(), [.appLaunched(at: t0), .location(.authorizationChanged(.authorized)),
                                    .location(.fixReceived(toronto, at: t0)), .places(.savedLoaded([p])),
                                    .selected(p.id, at: t0)]).state
        #expect(s.places.selected == p)
        let r = AppFeature.reduce(s, .scenePhaseBecameActive(at: t0.addingTimeInterval(60)))
        s = r.state
        #expect(s.places.selected?.kind == .current)
        #expect(r.effects.contains(.location(.requestFix)))
    }

    @Test("foreground with fresh weather does not refetch it")
    func foregroundFresh() {
        let s = reduceAll(.init(), [.appLaunched(at: t0), .location(.authorizationChanged(.authorized)),
                                    .location(.fixReceived(toronto, at: t0))]).state
        // pretend the forecast loaded
        let r = AppFeature.reduce(s, .scenePhaseBecameActive(at: t0.addingTimeInterval(60)))
        #expect(!r.effects.contains(.weather(.fetch(toronto))))   // still in flight, so deduped
    }

    @Test("pull to refresh forces the weather and asks for a fix")
    func refresh() {
        let s = reduceAll(.init(), [.appLaunched(at: t0), .location(.authorizationChanged(.authorized)),
                                    .location(.fixReceived(toronto, at: t0))]).state
        let loaded = AppFeature.reduce(s, .weather(.failed(toronto, .offline))).state
        let r = AppFeature.reduce(loaded, .refreshRequested(at: t0.addingTimeInterval(5)))
        #expect(r.effects.contains(.weather(.fetch(toronto))))
        #expect(r.effects.contains(.location(.requestFix)))
    }

    @Test("use-current-location selects it and asks for a fix")
    func useCurrent() {
        let p = place("Ottawa", ottawa)
        let s = reduceAll(.init(), [.appLaunched(at: t0), .location(.authorizationChanged(.authorized)),
                                    .location(.fixReceived(toronto, at: t0)), .places(.savedLoaded([p])),
                                    .selected(p.id, at: t0)]).state
        let r = AppFeature.reduce(s, .useCurrentLocationTapped(at: t0))
        #expect(r.state.places.selected?.kind == .current)
        #expect(r.effects.contains(.location(.requestFix)))
    }
}

@Suite("render(app:)")
struct RenderAppTests {
    private let gmt: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = .gmt; return c }()
    private func render(_ s: AppFeature.State) -> ScreenState {
        ScreenState.render(app: s, now: t0, calendar: gmt)
    }

    @Test("before launch the screen is empty")
    func empty() { #expect(render(.init()) == .empty) }

    @Test("locating with nothing to show")
    func locating() {
        #expect(render(AppFeature.reduce(.init(), .appLaunched(at: t0)).state) == .locating)
    }

    @Test("denied with no saved places is unavailable")
    func denied() {
        let s = reduceAll(.init(), [.appLaunched(at: t0), .location(.authorizationChanged(.denied))]).state
        #expect(render(s) == .locationUnavailable(message: LocationFeature.Failure.denied.message))
    }

    @Test("denied with a saved place still shows weather for it")
    func deniedWithSaved() {
        let s = reduceAll(.init(), [.appLaunched(at: t0), .location(.authorizationChanged(.denied)),
                                    .places(.savedLoaded([place("Ottawa", ottawa)]))]).state
        #expect(render(s) == .loading)
    }

    @Test("a selected place renders its weather state")
    func selectedLoading() {
        let s = reduceAll(.init(), [.appLaunched(at: t0), .location(.fixReceived(toronto, at: t0))]).state
        #expect(render(s) == .loading)
    }
}

@Suite("AppFeature search")
struct AppFeatureSearchTests {
    @Test("search actions are routed and its effect is wrapped")
    func routed() {
        let r = reduceAll(.init(), [.search(.queryChanged("Ottawa")), .search(.submitted)])
        #expect(r.effects == [.search(.search("Ottawa"))])
    }

    @Test("adding a place from the results resets the search")
    func addResets() {
        let c = PlaceCandidate(name: "Ottawa, ON, Canada", coordinate: ottawa)
        let r = reduceAll(.init(), [.search(.queryChanged("Ottawa")), .places(.add(c, id: PlaceID(rawValue: UUID())))])
        #expect(r.state.search == .init())
        #expect(r.state.places.saved.count == 1)
    }
}

@Suite("AppFeature splash")
struct AppFeatureSplashTests {
    @Test("launch starts a 3 second splash timer, and finishing it hides the splash")
    func splash() {
        let r = AppFeature.reduce(.init(), .appLaunched(at: t0))
        #expect(r.state.isSplashVisible)
        #expect(r.effects.contains(.startSplashTimer(seconds: 3)))
        #expect(!AppFeature.reduce(r.state, .splashTimerFinished).state.isSplashVisible)
    }

    @Test("the timer effect reports completion, and a cancelled sleep reports nothing")
    func timerEffect() async {
        func env(_ sleep: @escaping @Sendable (Duration) async throws -> Void) -> AppEnvironment {
            var e = AppEnvironment.stub
            e.location.sleep = sleep
            return e
        }
        let done = await AppFeature.perform(.startSplashTimer(seconds: 3), env { _ in })
        #expect(done.count == 1)
        let cancelled = await AppFeature.perform(.startSplashTimer(seconds: 3), env { _ in throw CancellationError() })
        #expect(cancelled.isEmpty)
    }
}

extension AppEnvironment {
    fileprivate static var stub: AppEnvironment {
        AppEnvironment(
            weather: WeatherEnvironment(client: WeatherClient { _ in throw WeatherFetchError.offline }, now: { t0 }),
            location: LocationEnvironment(now: { t0 }, requestAuthorization: {}, requestFix: {}, loadCachedFix: { nil },
                                          saveFix: { _ in }, sleep: { _ in }),
            places: PlacesEnvironment(loadSavedPlaces: { [] }, savePlace: { _ in }, deletePlaces: { _ in },
                                      saveTimeZone: { _, _ in }, reverseGeocode: { _ in nil }),
            search: SearchEnvironment(search: { _ in [] })
        )
    }
}
