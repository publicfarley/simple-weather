# Decisions

Choices that shape the code and aren't obvious from reading it.

| Decision | Choice | Why |
|---|---|---|
| Weather source | WeatherKit SDK | First party, no key or server. WeatherKit types have no public initializers, so `WeatherLive` copies the fields the app uses into a plain `WeatherSnapshot` value, and all windowing and mapping runs on that in the core. Apple Weather attribution is shown in About. |
| Place search | MapKit `MKLocalSearch` | First party, no key, token, server or quota. The app makes no HTTP calls of its own. A superseded search isn't cancelled; the reducer drops its stale result. |
| Where the core lives | Local Swift package `Packages/SimpleWeatherCore` | The compiler enforces that `WeatherCore` imports no WeatherKit, CoreLocation, MapKit or SwiftUI, and core tests run with `swift test` without a simulator. |
| Saved-place duplicates | Refused within 1 km | Same haversine rule as the "significant move" check (`Geo.isDuplicate`). |
| Loading delays | None | Refresh waits for the real location fix, or a 5 s timeout (`LocationFeature.requestTimeoutSeconds`). |
| Forecast freshness | Refetch after 30 minutes | Keeps WeatherKit calls (billed per call) low: one combined call per refresh (`Staleness.forecastMaxAge`). |
| "Today" windows | The place's time zone | `Place` stores a time zone (from `MKMapItem.timeZone`, or reverse geocoding for the current location), so daily and hourly windows are correct for places in other zones. |
| Persistence | One JSON file behind the `PlaceStore` actor | Replaced SwiftData in 2.0: plain values in and out, and no `@Model` objects to keep off the main actor. Rows that fail validation are dropped, and an unreadable file counts as empty. No migration from the old SwiftData store. |
