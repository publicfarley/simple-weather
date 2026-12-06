import Foundation
import Testing
@testable import WeatherCore

private func coord(_ la: Double, _ lo: Double) -> Coordinate { Coordinate(latitude: la, longitude: lo)! }

@Suite("Coordinate")
struct CoordinateTests {
    @Test("valid", arguments: [(0.0, 0.0), (90, 180), (-90, -180), (43.65, -79.38)])
    func valid(la: Double, lo: Double) { #expect(Coordinate(latitude: la, longitude: lo) != nil) }

    @Test("invalid", arguments: [(90.1, 0.0), (-90.1, 0), (0, 180.1), (0, -180.1), (.nan, 0), (0, .infinity)])
    func invalid(la: Double, lo: Double) { #expect(Coordinate(latitude: la, longitude: lo) == nil) }
}

@Suite("PlaceName")
struct PlaceNameTests {
    @Test("display", arguments: [
        (PlaceName(locality: "Toronto", region: "ON", country: "Canada"), "Toronto, ON, Canada"),
        (PlaceName(locality: "Toronto", country: "Canada"), "Toronto, Canada"),
        (PlaceName(country: "Canada"), "Canada"),
        (PlaceName(), "Unknown Location"),
    ])
    func display(name: PlaceName, expected: String) { #expect(name.display == expected) }

    @Test("short", arguments: [
        (PlaceName(locality: "Toronto", region: "ON"), "Toronto"),
        (PlaceName(), "Unknown Location"),
    ])
    func short(name: PlaceName, expected: String) { #expect(name.short == expected) }

    @Test("short from stored string", arguments: [("Paris, France", "Paris"), ("Paris", "Paris"), ("", "")])
    func shortFromString(s: String, expected: String) { #expect(PlaceName.short(fromDisplay: s) == expected) }
}

@Suite("Geo")
struct GeoTests {
    @Test("known distance Toronto to Montreal is about 504 km")
    func knownDistance() {
        let d = Geo.distanceMeters(coord(43.6532, -79.3832), coord(45.5017, -73.5673))
        #expect(abs(d - 504_000) < 5_000)
    }

    @Test("distance to self is zero")
    func zero() { #expect(Geo.distanceMeters(coord(10, 10), coord(10, 10)) == 0) }

    @Test("antipodal points do not produce NaN")
    func antipodal() { #expect(Geo.distanceMeters(coord(0, 0), coord(0, 180)).isFinite) }

    // 0.01 degrees of latitude is about 1112 m; 0.005 is about 556 m.
    @Test("significant move", arguments: [(0.005, false), (0.01, true), (0.0, false)])
    func significantMove(dLat: Double, expected: Bool) {
        #expect(Geo.isSignificantMove(from: coord(43, -79), to: coord(43 + dLat, -79)) == expected)
    }

    @Test("duplicate within 1 km")
    func duplicates() {
        let saved = [coord(43, -79), coord(10, 10)]
        #expect(Geo.isDuplicate(coord(43.004, -79), in: saved))
        #expect(!Geo.isDuplicate(coord(43.02, -79), in: saved))
        #expect(!Geo.isDuplicate(coord(1, 1), in: []))
    }
}

@Suite("Staleness")
struct StalenessTests {
    let now = Date(timeIntervalSince1970: 1_000_000)

    @Test("boundary", arguments: [(0.0, false), (1799, false), (1800, false), (1801, true)])
    func forecast(age: Double, expected: Bool) {
        #expect(Staleness.needsRefresh(fetchedAt: now.addingTimeInterval(-age), now: now) == expected)
    }

    @Test("24h location", arguments: [(86_400.0, false), (86_401, true)])
    func location(age: Double, expected: Bool) {
        #expect(Staleness.isStale(cachedAt: now.addingTimeInterval(-age), now: now, maxAge: Staleness.locationMaxAge) == expected)
    }

    @Test("future timestamp is not stale")
    func future() { #expect(!Staleness.isStale(cachedAt: now.addingTimeInterval(60), now: now, maxAge: 1)) }
}

struct Slot: Dated, HasPrecipitationChance, Equatable {
    let date: Date
    var precipitationChance: Double = 0
}

@Suite("ForecastWindows")
struct ForecastWindowsTests {
    static var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }
    let cal = Self.cal
    // 2026-06-10 10:30 UTC
    var now: Date { cal.date(from: DateComponents(year: 2026, month: 6, day: 10, hour: 10, minute: 30))! }
    func hour(_ h: Int, day: Int = 10, p: Double = 0) -> Slot {
        Slot(date: cal.date(from: DateComponents(year: 2026, month: 6, day: day, hour: h))!, precipitationChance: p)
    }

    @Test("hourly keeps future hours up to end of day, drops past")
    func hourlyRestOfDay() {
        let hours = [hour(9), hour(11), hour(23), hour(0, day: 11), hour(1, day: 11)]
        let result = ForecastWindows.hourly(hours, now: now, calendar: cal)
        // end of day is 00:00 on the 11th, inclusive per existing behaviour
        #expect(result.map(\.date) == [hour(11), hour(23), hour(0, day: 11)].map(\.date))
    }

    @Test("hourly caps at 12")
    func hourlyCap() {
        let early = cal.date(from: DateComponents(year: 2026, month: 6, day: 10, hour: 0, minute: 0))!
        let hours = (0..<24).map { hour($0) }
        #expect(ForecastWindows.hourly(hours, now: early, calendar: cal).count == 12)
    }

    @Test("daily starts today and caps at 7")
    func dailyWindow() {
        let days = (8...20).map { hour(0, day: $0) }
        let result = ForecastWindows.daily(days, now: now, calendar: cal)
        #expect(result.count == 7)
        #expect(result.first?.date == hour(0, day: 10).date)
    }

    @Test("daily with only past days is empty")
    func dailyPast() { #expect(ForecastWindows.daily([hour(0, day: 8)], now: now, calendar: cal).isEmpty) }

    @Test("max precipitation of rest of day")
    func maxPrecip() {
        let hours = [hour(9, p: 0.9), hour(12, p: 0.2), hour(15, p: 0.6)]
        #expect(ForecastWindows.maxPrecipitationRestOfToday(hours, now: now, calendar: cal) == 0.6)
    }

    @Test("max precipitation is nil when nothing remains")
    func maxPrecipNil() {
        #expect(ForecastWindows.maxPrecipitationRestOfToday([hour(9, p: 1)], now: now, calendar: cal) == nil)
        #expect(ForecastWindows.maxPrecipitationRestOfToday([Slot](), now: now, calendar: cal) == nil)
    }

    @Test("isToday")
    func today() {
        #expect(ForecastWindows.isToday(hour(23).date, now: now, calendar: cal))
        #expect(!ForecastWindows.isToday(hour(1, day: 11).date, now: now, calendar: cal))
    }
}

@Suite("WeatherSymbols and formatting")
struct SymbolTests {
    @Test("filled mapping", arguments: [
        ("sun.max", "sun.max.fill"), ("cloud.bolt.rain", "cloud.bolt.rain.fill"),
        ("cloud.fill", "cloud.fill"), ("wind", "wind"), ("tornado", "tornado"), ("mystery", "mystery"),
    ])
    func filled(input: String, expected: String) { #expect(WeatherSymbols.filledSymbol(for: input) == expected) }

    @Test("tint", arguments: [
        ("sun.max.fill", WeatherSymbols.Tint.sun), ("cloud.sun.fill", .sun),
        ("cloud.rain.fill", .rain), ("cloud.drizzle", .rain), ("cloud.snow", .snow),
        ("cloud.fill", .cloud), ("cloud.fog", .cloud), ("moon.fill", .neutral), ("", .neutral),
    ])
    func tint(input: String, expected: WeatherSymbols.Tint) { #expect(WeatherSymbols.tint(for: input) == expected) }

    @Test("precipitation text", arguments: [
        (0.0, "Trace"), (0.05, "Trace"), (0.5, "0.5 mm/h"), (2.0, "2 mm/h"), (7.6, "8 mm/h"),
    ])
    func precipitation(mmh: Double, expected: String) {
        let m = Measurement(value: mmh / 3600 / 1000, unit: UnitSpeed.metersPerSecond)
        #expect(WeatherFormatting.precipitation(m) == expected)
    }
}
