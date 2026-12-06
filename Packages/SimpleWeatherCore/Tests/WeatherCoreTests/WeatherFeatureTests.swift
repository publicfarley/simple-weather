import Foundation
import Testing
@testable import WeatherCore

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
private let gmt: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = .gmt; return c }()
private let toronto = Coordinate(latitude: 43.65, longitude: -79.38)!
private let paris = Coordinate(latitude: 48.85, longitude: 2.35)!

private func c(_ v: Double) -> Measurement<UnitTemperature> { .init(value: v, unit: .celsius) }

private func snapshot(at now: Date, hours: Int = 30, days: Int = 10) -> WeatherSnapshot {
    WeatherSnapshot(
        current: .init(date: now, temperature: c(20), apparentTemperature: c(19),
                       windSpeed: .init(value: 2, unit: .metersPerSecond), windDirection: nil, humidity: 0.4,
                       uvIndex: 7, conditionRaw: "clear", conditionDescription: "Clear", symbolName: "sun.max",
                       precipitationIntensity: nil, pressure: .init(value: 1010, unit: .hectopascals)),
        hourly: (1...max(hours, 1)).prefix(hours).map {
            .init(date: now.addingTimeInterval(Double($0) * 3600), temperature: c(18), conditionRaw: "clear",
                  conditionDescription: "Clear", symbolName: "sun.max", precipitationChance: 0.2)
        },
        daily: (0..<days).map {
            .init(date: gmt.startOfDay(for: now).addingTimeInterval(Double($0) * 86_400), high: c(25), low: c(12),
                  conditionRaw: "clear", conditionDescription: "Clear", symbolName: "sun.max", precipitationChance: 0.1)
        }
    )
}

private func forecast(fetchedAt: Date = t0) -> Forecast {
    try! Forecast(snapshot: snapshot(at: fetchedAt), fetchedAt: fetchedAt)
}

private func state(_ pairs: [(Coordinate, LoadState<Forecast>)] = [], inFlight: Set<Coordinate> = []) -> WeatherFeature.State {
    .init(forecasts: Dictionary(uniqueKeysWithValues: pairs), inFlight: inFlight)
}

@Suite("WeatherFeature reducer")
struct WeatherFeatureReducerTests {
    @Test("first request starts loading and emits one fetch")
    func firstRequest() {
        let r = WeatherFeature.reduce(.init(), .requested(toronto, at: t0, force: false))
        #expect(r.state.forecasts[toronto] == .loading(previous: nil))
        #expect(r.state.inFlight == [toronto])
        #expect(r.effects == [.fetch(toronto)])
    }

    @Test("second request for the same coordinate while in flight emits nothing")
    func inFlightDedupe() {
        let first = WeatherFeature.reduce(.init(), .requested(toronto, at: t0, force: false))
        let second = WeatherFeature.reduce(first.state, .requested(toronto, at: t0, force: true))
        #expect(second.effects.isEmpty)
        #expect(second.state == first.state)
    }

    @Test("different coordinates fetch independently")
    func independent() {
        let a = WeatherFeature.reduce(.init(), .requested(toronto, at: t0, force: false))
        let b = WeatherFeature.reduce(a.state, .requested(paris, at: t0, force: false))
        #expect(b.effects == [.fetch(paris)])
        #expect(b.state.inFlight == [toronto, paris])
    }

    @Test("fresh forecast is not refetched unless forced")
    func freshNotRefetched() {
        let s = state([(toronto, .loaded(forecast(fetchedAt: t0)))])
        let soon = t0.addingTimeInterval(10 * 60)
        #expect(WeatherFeature.reduce(s, .requested(toronto, at: soon, force: false)).effects.isEmpty)
        #expect(WeatherFeature.reduce(s, .requested(toronto, at: soon, force: true)).effects == [.fetch(toronto)])
    }

    @Test("stale forecast refetches and stays visible as previous")
    func staleWhileRevalidate() {
        let old = forecast(fetchedAt: t0)
        let s = state([(toronto, .loaded(old))])
        let later = t0.addingTimeInterval(31 * 60)
        let r = WeatherFeature.reduce(s, .requested(toronto, at: later, force: false))
        #expect(r.state.forecasts[toronto] == .loading(previous: old))
        #expect(r.effects == [.fetch(toronto)])
    }

    @Test("loaded stores the forecast and clears in-flight")
    func loaded() {
        let started = WeatherFeature.reduce(.init(), .requested(toronto, at: t0, force: false)).state
        let f = forecast()
        let r = WeatherFeature.reduce(started, .loaded(toronto, f))
        #expect(r.state.forecasts[toronto] == .loaded(f))
        #expect(r.state.inFlight.isEmpty)
        #expect(r.effects.isEmpty)
    }

    @Test("failure keeps the previous forecast and clears in-flight")
    func failureKeepsPrevious() {
        let old = forecast()
        let s = state([(toronto, .loading(previous: old))], inFlight: [toronto])
        let r = WeatherFeature.reduce(s, .failed(toronto, .offline))
        #expect(r.state.forecasts[toronto] == .failed(.offline, previous: old))
        #expect(r.state.inFlight.isEmpty)
    }

    @Test("failure with nothing before it has no previous")
    func failureNoPrevious() {
        let started = WeatherFeature.reduce(.init(), .requested(toronto, at: t0, force: false)).state
        let r = WeatherFeature.reduce(started, .failed(toronto, .timedOut))
        #expect(r.state.forecasts[toronto] == .failed(.timedOut, previous: nil))
    }

    @Test("a failed coordinate can be retried")
    func retryAfterFailure() {
        let s = state([(toronto, .failed(.offline, previous: nil))])
        #expect(WeatherFeature.reduce(s, .requested(toronto, at: t0, force: false)).effects == [.fetch(toronto)])
    }
}

private actor Calls { var n = 0; func bump() { n += 1 } }

@Suite("WeatherFeature effects through the Store")
struct WeatherFeatureEffectTests {
    @Test("fetch effect loads a parsed forecast")
    @MainActor
    func success() async {
        let calls = Calls()
        let env = WeatherEnvironment(client: .init { _ in await calls.bump(); return snapshot(at: t0) }, now: { t0 })
        let store = Store<WeatherFeature>(initial: .init(), environment: env)
        await store.send(.requested(toronto, at: t0, force: false))
        await store.send(.requested(toronto, at: t0, force: false))   // fresh: no second call
        #expect(await calls.n == 1)
        guard case let .loaded(f)? = store.state.forecasts[toronto] else { Issue.record("not loaded"); return }
        #expect(f.fetchedAt == t0)
        #expect(f.current.symbolName == "sun.max.fill")
    }

    @Test("client errors are mapped into the state")
    @MainActor
    func failure() async {
        let env = WeatherEnvironment(client: .init { _ in throw URLError(.notConnectedToInternet) }, now: { t0 })
        let store = Store<WeatherFeature>(initial: .init(), environment: env)
        await store.send(.requested(toronto, at: t0, force: false))
        #expect(store.state.forecasts[toronto] == .failed(.offline, previous: nil))
        #expect(store.state.inFlight.isEmpty)
    }

    @Test("unparseable snapshots become malformed, not a crash")
    @MainActor
    func malformed() async {
        let bad = WeatherSnapshot(current: .init(date: t0, temperature: c(.nan), apparentTemperature: c(1),
            windSpeed: .init(value: 1, unit: .metersPerSecond), windDirection: nil, humidity: 0.1, uvIndex: 1,
            conditionRaw: "clear", conditionDescription: "", symbolName: "sun.max", precipitationIntensity: nil,
            pressure: .init(value: 1000, unit: .hectopascals)), hourly: [], daily: [])
        let env = WeatherEnvironment(client: .init { _ in bad }, now: { t0 })
        let store = Store<WeatherFeature>(initial: .init(), environment: env)
        await store.send(.requested(toronto, at: t0, force: false))
        guard case .failed(.malformed, previous: nil)? = store.state.forecasts[toronto] else {
            Issue.record("expected malformed"); return
        }
    }
}

@Suite("render → ScreenState")
struct RenderTests {
    private func render(_ loc: LocationStatus, _ s: WeatherFeature.State, now: Date = t0) -> ScreenState {
        ScreenState.render(location: loc, weather: s, now: now, calendar: gmt)
    }

    @Test("location states win before any weather is considered")
    func locationStates() {
        #expect(render(.none, .init()) == .empty)
        #expect(render(.locating, .init()) == .locating)
        #expect(render(.unavailable("denied"), .init()) == .locationUnavailable(message: "denied"))
    }

    @Test("no forecast entry yet shows loading")
    func idle() {
        #expect(render(.ready(toronto), .init()) == .loading)
    }

    @Test("loading with nothing before shows loading")
    func loadingNoPrevious() {
        #expect(render(.ready(toronto), state([(toronto, .loading(previous: nil))], inFlight: [toronto])) == .loading)
    }

    @Test("loading with a previous forecast shows it as refreshing")
    func loadingWithPrevious() {
        let s = state([(toronto, .loading(previous: forecast()))], inFlight: [toronto])
        guard case let .showing(data, isRefreshing) = render(.ready(toronto), s) else { Issue.record("expected showing"); return }
        #expect(isRefreshing)
        #expect(data.current.temperature == c(20))
    }

    @Test("loaded shows data windowed to 12 hours and 7 days")
    func loadedWindowed() {
        let s = state([(toronto, .loaded(forecast()))])
        guard case let .showing(data, isRefreshing) = render(.ready(toronto), s) else { Issue.record("expected showing"); return }
        #expect(!isRefreshing)
        #expect(data.hourly.count <= ForecastWindows.maxHours)
        #expect(data.daily.count == 7)
        #expect(data.fetchedAt == t0)
    }

    @Test("rest-of-today precipitation comes from the windowed hours")
    func restOfToday() {
        let s = state([(toronto, .loaded(forecast()))])
        guard case let .showing(data, _) = render(.ready(toronto), s) else { Issue.record("expected showing"); return }
        #expect(data.precipitationChanceToday == 0.2)
        #expect(data.todaysDailyChance == 0.1)
    }

    @Test("failure with a previous forecast keeps showing it")
    func failedKeepsPrevious() {
        let s = state([(toronto, .failed(.offline, previous: forecast()))])
        guard case let .showing(_, isRefreshing) = render(.ready(toronto), s) else { Issue.record("expected showing"); return }
        #expect(!isRefreshing)
    }

    @Test("failure with nothing to show is noData carrying the error")
    func failedNoPrevious() {
        #expect(render(.ready(toronto), state([(toronto, .failed(.offline, previous: nil))])) == .noData(.offline))
    }

    @Test("only the selected coordinate is rendered")
    func selection() {
        let s = state([(paris, .loaded(forecast()))])
        #expect(render(.ready(toronto), s) == .loading)
    }
}

@Suite("AppFeature routes the weather slice")
struct AppFeatureTests {
    @Test("weather actions and effects are wrapped")
    func wraps() {
        let r = AppFeature.reduce(.init(), .weather(.requested(toronto, at: t0, force: false)))
        #expect(r.state.weather.inFlight == [toronto])
        #expect(r.effects == [.weather(.fetch(toronto))])
    }
}
