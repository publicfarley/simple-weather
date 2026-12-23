import Foundation
import Testing
@testable import WeatherCore

private struct FixtureError: Error {}

/// 2027-01-15 08:00 UTC; `today` is that day's midnight UTC.
private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
private let today = t0.addingTimeInterval(-8 * 3600)
private let dayLength: TimeInterval = 86_400

private func coord(_ latitude: Double, _ longitude: Double) throws -> Coordinate {
    guard let c = Coordinate(latitude: latitude, longitude: longitude) else { throw FixtureError() }
    return c
}

private func temp(_ value: Double) -> Measurement<UnitTemperature> { .init(value: value, unit: .celsius) }

private func current(temperature: Double = 4) -> WeatherSnapshot.Current {
    .init(date: t0, temperature: temp(temperature), apparentTemperature: temp(1),
          windSpeed: .init(value: 3, unit: .metersPerSecond), windDirection: nil, humidity: 0.6, uvIndex: 1,
          conditionRaw: "partlyCloudy", conditionDescription: "Partly Cloudy", symbolName: "cloud.sun",
          precipitationIntensity: nil, pressure: .init(value: 1012, unit: .hectopascals), cloudCover: 0.5,
                       visibility: .init(value: 20, unit: .kilometers), isDaylight: true)
}

private func day(_ start: Date, high: Double, low: Double) -> WeatherSnapshot.Day {
    .init(date: start, high: temp(high), low: temp(low), conditionRaw: "partlyCloudy",
          conditionDescription: "Partly Cloudy", symbolName: "cloud.sun", precipitationChance: 0.1)
}

/// Yesterday 1/-5, today 6/-1, tomorrow 9/2.
private let threeDays = [
    day(today - dayLength, high: 1, low: -5),
    day(today, high: 6, low: -1),
    day(today + dayLength, high: 9, low: 2),
]

private func forecast(fetchedAt: Date = t0, temperature: Double = 4) throws -> Forecast {
    try Forecast(snapshot: WeatherSnapshot(current: current(temperature: temperature), hourly: [], daily: threeDays),
                 fetchedAt: fetchedAt)
}

private func summarySnapshot(temperature: Double = 4, daily: [WeatherSnapshot.Day] = threeDays) -> WeatherSummarySnapshot {
    WeatherSummarySnapshot(current: current(temperature: temperature), daily: daily)
}

private func summary(fetchedAt: Date = t0, temperature: Double = 4) throws -> WeatherSummary {
    try WeatherSummary(snapshot: summarySnapshot(temperature: temperature), fetchedAt: fetchedAt)
}

private func place(_ n: UInt8, _ name: String, _ c: Coordinate, kind: Place.Kind = .saved) -> Place {
    let id = kind == .current
        ? PlaceID.current
        : PlaceID(rawValue: UUID(uuid: (n, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)))
    return Place(id: id, name: name, coordinate: c, kind: kind)
}

// MARK: - Building a summary

@Suite("WeatherSummary")
struct WeatherSummaryTests {
    @Test("a summary built from a full forecast")
    func fromForecast() throws {
        let s = WeatherSummary(forecast: try forecast(), now: t0)
        #expect(s.temperature == temp(4))
        #expect(s.condition == .partlyCloudy)
        #expect(s.conditionDescription == "Partly Cloudy")
        #expect(s.symbolName == WeatherSymbols.filledSymbol(for: "cloud.sun"))
        #expect(s.high == temp(6))
        #expect(s.low == temp(-1))
        #expect(s.fetchedAt == t0)
    }

    @Test("today's high and low come from the day that contains now")
    func dayContainingNow() throws {
        let f = try forecast()
        let lateToday = WeatherSummary(forecast: f, now: today + 23 * 3600)
        #expect(lateToday.high == temp(6))
        #expect(lateToday.low == temp(-1))
        let tomorrow = WeatherSummary(forecast: f, now: today + dayLength + 3600)
        #expect(tomorrow.high == temp(9))
        #expect(tomorrow.low == temp(2))
    }

    @Test("the summary response is parsed into a summary")
    func parsesSnapshot() throws {
        let s = try summary(fetchedAt: t0)
        #expect(s.temperature == temp(4))
        #expect(s.condition == .partlyCloudy)
        #expect(s.conditionDescription == "Partly Cloudy")
        #expect(s.symbolName == WeatherSymbols.filledSymbol(for: "cloud.sun"))
        #expect(s.high == temp(6))
        #expect(s.low == temp(-1))
        #expect(s.fetchedAt == t0)
    }

    @Test("a non-finite temperature is rejected as malformed")
    func rejectsNonFinite() {
        #expect(throws: WeatherFetchError.self) {
            try WeatherSummary(snapshot: summarySnapshot(temperature: .nan), fetchedAt: t0)
        }
    }

    @Test("with no daily entry for today, high and low are empty")
    func noMatchingDay() throws {
        let s = try WeatherSummary(snapshot: summarySnapshot(daily: [day(today + 5 * dayLength, high: 9, low: 2)]),
                                   fetchedAt: t0)
        #expect(s.temperature == temp(4))
        #expect(s.high == nil)
        #expect(s.low == nil)
    }
}

// MARK: - Summaries feature

@Suite("SummariesFeature reducer")
struct SummariesFeatureTests {
    @Test("a summary 10 minutes old is not refetched")
    func freshNotRefetched() throws {
        let mumbai = try coord(18.96, 72.83)
        let state = SummariesFeature.State(summaries: [mumbai: .loaded(try summary(fetchedAt: t0))])
        let r = SummariesFeature.reduce(state, .requested([mumbai], at: t0 + 600))
        #expect(r.effects.isEmpty)
        #expect(r.state == state)
    }

    @Test("a stale summary is refetched and stays visible while it loads")
    func staleRefetched() throws {
        let mumbai = try coord(18.96, 72.83)
        let old = try summary(fetchedAt: t0)
        let r = SummariesFeature.reduce(.init(summaries: [mumbai: .loaded(old)]), .requested([mumbai], at: t0 + 31 * 60))
        #expect(r.effects == [.fetch(mumbai)])
        #expect(r.state.summaries[mumbai] == .loading(previous: old))
        #expect(r.state.inFlight == [mumbai])
    }

    @Test("a fetch already in progress is not repeated")
    func inFlightNotRepeated() throws {
        let mumbai = try coord(18.96, 72.83)
        let first = SummariesFeature.reduce(.init(), .requested([mumbai], at: t0))
        let second = SummariesFeature.reduce(first.state, .requested([mumbai], at: t0))
        #expect(second.effects.isEmpty)
        #expect(second.state == first.state)
    }

    @Test("success stores the summary and clears the in-progress mark")
    func loadedStores() throws {
        let mumbai = try coord(18.96, 72.83)
        let loading = SummariesFeature.reduce(.init(), .requested([mumbai], at: t0)).state
        let s = try summary(fetchedAt: t0)
        let r = SummariesFeature.reduce(loading, .loaded(mumbai, s))
        #expect(r.state.summaries[mumbai] == .loaded(s))
        #expect(r.state.inFlight.isEmpty)
    }

    @Test("failure keeps the old summary and clears the in-progress mark")
    func failedKeepsOld() throws {
        let mumbai = try coord(18.96, 72.83)
        let old = try summary(fetchedAt: t0)
        let loading = SummariesFeature.reduce(.init(summaries: [mumbai: .loaded(old)]),
                                              .requested([mumbai], at: t0 + 31 * 60)).state
        let r = SummariesFeature.reduce(loading, .failed(mumbai, .offline))
        #expect(r.state.summaries[mumbai] == .failed(.offline, previous: old))
        #expect(r.state.inFlight.isEmpty)
    }

    @Test("the fetch effect turns a client response into a result")
    func performFetch() async throws {
        let mumbai = try coord(18.96, 72.83)
        let ok = WeatherEnvironment(
            client: WeatherClient(fetch: { _ in throw WeatherFetchError.offline },
                                  fetchSummary: { _ in summarySnapshot() }),
            now: { t0 })
        let loaded = await SummariesFeature.perform(.fetch(mumbai), ok)
        guard case let .loaded(c, s)? = loaded.first else { Issue.record("expected loaded, got \(loaded)"); return }
        #expect(c == mumbai)
        #expect(s == (try summary(fetchedAt: t0)))

        let offline = WeatherEnvironment(
            client: WeatherClient(fetch: { _ in throw WeatherFetchError.offline },
                                  fetchSummary: { _ in throw WeatherFetchError.offline }),
            now: { t0 })
        let failed = await SummariesFeature.perform(.fetch(mumbai), offline)
        guard case let .failed(c2, error)? = failed.first else { Issue.record("expected failed, got \(failed)"); return }
        #expect(c2 == mumbai)
        #expect(error == .offline)
    }
}

// MARK: - App wiring and card data

@Suite("AppFeature summaries")
struct AppFeatureSummaryTests {
    @Test("opening the sheet fetches every place that has no data")
    func openingFetchesAll() throws {
        let toronto = try coord(43.65, -79.38), mumbai = try coord(18.96, 72.83), lisbon = try coord(38.72, -9.14)
        var s = AppFeature.State()
        s.places = PlacesFeature.State(saved: [place(1, "Mumbai, MH, India", mumbai), place(2, "Lisbon, Portugal", lisbon)],
                                       current: place(0, "Oakville, ON, Canada", toronto, kind: .current))
        let r = AppFeature.reduce(s, .locationsOpened(at: t0))
        #expect(r.effects == [.summaries(.fetch(toronto)), .summaries(.fetch(mumbai)), .summaries(.fetch(lisbon))])
        #expect(r.state.summaries.summaries[toronto] == .loading(previous: nil))
        #expect(r.state.summaries.summaries[mumbai] == .loading(previous: nil))
        #expect(r.state.summaries.summaries[lisbon] == .loading(previous: nil))
    }

    @Test("the selected place reuses its fresh forecast instead of fetching a summary")
    func selectedReusesForecast() throws {
        let toronto = try coord(43.65, -79.38), mumbai = try coord(18.96, 72.83)
        var s = AppFeature.State()
        s.places = PlacesFeature.State(saved: [place(1, "Mumbai, MH, India", mumbai)],
                                       current: place(0, "Oakville, ON, Canada", toronto, kind: .current))
        s.weather.forecasts[toronto] = .loaded(try forecast(fetchedAt: t0))
        let r = AppFeature.reduce(s, .locationsOpened(at: t0 + 600))
        #expect(r.effects == [.summaries(.fetch(mumbai))])
    }

    @Test("the full forecast wins over a summary when it is newer, and not when it is older")
    func forecastWinsWhenNewer() throws {
        let toronto = try coord(43.65, -79.38)
        var s = AppFeature.State()
        s.weather.forecasts[toronto] = .loaded(try forecast(fetchedAt: t0 + 60, temperature: 4))
        s.summaries.summaries[toronto] = .loaded(try summary(fetchedAt: t0, temperature: 10))
        #expect(s.cardSummary(for: toronto, now: t0 + 120).value?.temperature == temp(4))

        s.weather.forecasts[toronto] = .loaded(try forecast(fetchedAt: t0 - 60, temperature: 4))
        #expect(s.cardSummary(for: toronto, now: t0 + 120).value?.temperature == temp(10))
    }

    @Test("a place with no forecast and no summary is idle")
    func neitherIsIdle() throws {
        #expect(AppFeature.State().cardSummary(for: try coord(38.72, -9.14), now: t0) == .idle)
    }
}

// MARK: - Live background

@Suite("Background for the selected place")
struct BackgroundWeatherTests {
    private func state(selected: Place, saved: [Place]) -> AppFeature.State {
        var s = AppFeature.State()
        s.places = .init(saved: saved, selection: selected.id)
        return s
    }

    @Test("a summary carries the background's weather")
    func summaryScene() throws {
        let expected = try forecast().current.scene
        #expect(try summary().scene == expected)
        #expect(try WeatherSummary(forecast: forecast(), now: t0).scene == expected)
    }

    @Test("the forecast decides, and the card's summary stands in while it loads")
    func standIn() throws {
        let lisbon = place(1, "Lisbon", try coord(38.72, -9.14))
        var s = state(selected: lisbon, saved: [lisbon])
        #expect(s.backgroundWeather == nil)

        s.summaries.summaries[lisbon.coordinate] = .loaded(try summary())
        s.weather.forecasts[lisbon.coordinate] = .loading(previous: nil)
        #expect(s.backgroundWeather == (try summary().scene))

        s.weather.forecasts[lisbon.coordinate] = .loaded(try forecast())
        s.summaries.summaries = [:]
        #expect(s.backgroundWeather == (try forecast().current.scene))
    }

    @Test("nothing is shown behind an error")
    func failure() throws {
        let lisbon = place(1, "Lisbon", try coord(38.72, -9.14))
        var s = state(selected: lisbon, saved: [lisbon])
        s.summaries.summaries[lisbon.coordinate] = .loaded(try summary())
        s.weather.forecasts[lisbon.coordinate] = .failed(.malformed("test"), previous: nil)
        #expect(s.backgroundWeather == nil)
    }

    @Test("scenery is prepared for every place, the selected one first")
    func order() throws {
        let toronto = place(9, "Toronto", try coord(43.65, -79.38), kind: .current)
        let lisbon = place(1, "Lisbon", try coord(38.72, -9.14)), dubai = place(2, "Dubai", try coord(25.2, 55.27))
        var s = state(selected: dubai, saved: [lisbon, dubai])
        s.places.current = toronto
        #expect(s.places.coordinates == [dubai, toronto, lisbon].map(\.coordinate))
        #expect(AppFeature.State().places.coordinates.isEmpty)
    }
}

// MARK: - Card name

@Suite("PlaceName detail")
struct PlaceNameDetailTests {
    @Test("the detail is everything after the first component",
          arguments: [("Mumbai, MH, India", "MH, India"), ("Lisbon", ""), ("Oakville, ON, Canada", "ON, Canada")])
    func detail(name: String, expected: String) {
        #expect(PlaceName.detail(fromDisplay: name) == expected)
    }
}

// MARK: - Time zones

@Suite("Place time zones")
struct PlaceTimeZoneTests {
    @Test("a place added from search keeps its time zone")
    func addedKeepsTimeZone() throws {
        let mumbai = try coord(18.96, 72.83)
        let kolkata = try #require(TimeZone(identifier: "Asia/Kolkata"))
        let id = PlaceID(rawValue: UUID(uuid: (9, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)))
        let candidate = PlaceCandidate(name: "Mumbai, MH, India", coordinate: mumbai, timeZone: kolkata)
        let r = PlacesFeature.reduce(.init(), .add(candidate, id: id))
        let added = Place(id: id, name: "Mumbai, MH, India", coordinate: mumbai, kind: .saved, timeZone: kolkata)
        #expect(r.state.saved == [added])
        #expect(r.effects == [.persistAdd(added)])
    }

    @Test("the current place gets its name and time zone from the address lookup")
    func currentGetsTimeZone() throws {
        let toronto = try coord(43.65, -79.38)
        let zone = try #require(TimeZone(identifier: "America/Toronto"))
        var s = PlacesFeature.reduce(.init(), .currentCoordinateChanged(toronto)).state
        s = PlacesFeature.reduce(s, .currentResolved(GeocodedPlace(name: "Oakville, ON, Canada", timeZone: zone), toronto)).state
        #expect(s.current?.name == "Oakville, ON, Canada")
        #expect(s.current?.timeZone == zone)
    }

    @Test("saved places without a time zone have one looked up once loaded")
    func backfillRequested() throws {
        let mumbai = try coord(18.96, 72.83), lisbon = try coord(38.72, -9.14)
        let zone = try #require(TimeZone(identifier: "Europe/Lisbon"))
        let missing = place(1, "Mumbai, MH, India", mumbai)
        let known = Place(id: place(2, "", lisbon).id, name: "Lisbon, Portugal", coordinate: lisbon, kind: .saved,
                          timeZone: zone)
        let r = PlacesFeature.reduce(.init(), .savedLoaded([missing, known]))
        #expect(r.effects == [.lookUpTimeZone(missing.id, mumbai)])
    }

    @Test("a looked-up time zone is applied to the saved place and persisted")
    func backfillApplied() throws {
        let mumbai = try coord(18.96, 72.83)
        let kolkata = try #require(TimeZone(identifier: "Asia/Kolkata"))
        let missing = place(1, "Mumbai, MH, India", mumbai)
        let loaded = PlacesFeature.reduce(.init(), .savedLoaded([missing])).state
        let r = PlacesFeature.reduce(loaded, .timeZoneResolved(missing.id, kolkata))
        #expect(r.state.saved.first?.timeZone == kolkata)
        #expect(r.effects == [.persistTimeZone(missing.id, kolkata)])
        let none = PlacesFeature.reduce(loaded, .timeZoneResolved(missing.id, nil))
        #expect(none.state == loaded)
        #expect(none.effects.isEmpty)
    }
}
