# SimpleWeather → Functional Core, Imperative Shell

Technical plan for moving SimpleWeather to the architecture described in
*Pure Functions. Clear Values. Predictable Swift.* Weather keeps coming from the
**WeatherKit SDK** (D1), and place search uses on-device **MapKit** (D6). The app
makes no HTTP calls of its own, so [Relay](https://github.com/publicfarley/relay)
is **not used** in this migration.

The article boils down to three rules, and every step below serves one of them:

> **Prefer values for information. Prefer pure functions for decisions. Give effects a clear owner.**

---

## 1. Where the app is today

The app is small (about 3.6k lines), but almost every decision is mixed in with an effect.

| Location | What's mixed together | Hidden inputs / effects |
|---|---|---|
| `Services/WeatherService.swift` | WeatherKit calls, 7-day/12-hour windowing, the "rest of today" precipitation rule, symbol mapping, a 30-minute cache, published UI flags | `Date()` ×6, `Calendar.current`, `WeatherService.shared`, `print`, a mutable cache dictionary on a `@MainActor` class |
| `Services/LocationManager.swift` | CLLocationManager delegate, the 1 km "significant move" rule, cache writes, auth state machine | CoreLocation, SwiftData through `LocationCache`, `DispatchQueue.main` |
| `Services/LocationStorage.swift` | Coordinate dedupe rule, plus persistence, plus in-memory "current location" | SwiftData save/fetch inside `init` |
| `Models/CachedLocation.swift` | `isStale` reads `timeIntervalSinceNow` (the article's `isOverdue` anti-pattern) | the clock |
| `Views/LocationTabView.swift`, `LocationListView.swift` | Startup orchestration, **polling loops** with `Task.sleep` (0.1 s → 2 s backoff, 5 s ceiling), 0.5 s debounce, fallbacks | clock, sleeps, three services through the environment |
| `Views/WeatherContentView.swift` | A 6-branch `if` ladder that picks the screen state, cache read then fetch, a 1 s "wait for GPS" sleep | services, clock |
| `Views/CurrentWeatherView.swift` | Reverse-geocodes **on its own** inside the view, plus colour rules | CLGeocoder |
| `ContentView.swift` | **Dead code** (the root is `LocationTabView`). Its `init` builds a *second* `ModelContainer`. | — |
| `CurrentWeather` / `DailyForecast` / `HourlyForecast` | `let id = UUID()`, so two decodes of the same data are never `==` | randomness |

Other facts that shape the plan:

- Weather comes from the **WeatherKit SDK**, and it stays that way (**D1, decided**). WeatherKit is wrapped as an effect, and its types are treated as boundary input that gets parsed into domain values.
- Place search moves from `CLGeocoder` to MapKit's `MKLocalSearch` (**D6, decided**). Both WeatherKit and MapKit do their own networking, so the app has no HTTP client and **Relay is dropped from this plan**. The `1.0.0` tag on `publicfarley/relay` (D2) stays in place for future use.
- The app target is `SWIFT_VERSION = 5.0` with an **iOS 18.4** deployment target. MapKit's newer geocoding types (`MKReverseGeocodingRequest`, `MKGeocodingRequest`) need iOS 26, so reverse geocoding needs an availability check (see §2.6).

---

## 2. Target architecture

```
┌─ Shell (SimpleWeather app target + WeatherLive) ────────────────────┐
│  SwiftUI views · Store · perform() interpreters                     │
│  WeatherKit SDK · MapKit search · CLLocationManager · geocoding      │
│  SwiftData actor · Clock / Calendar / sleep live implementations    │
│                                                                     │
│   ┌─ Boundary ───────────────────────────────────────────────────┐  │
│   │  WeatherKit Weather → WeatherSnapshot → Forecast (WeatherLive)│  │
│   │  MKMapItem → PlaceCandidate (WeatherLive, field copy)        │  │
│   │  PlaceCandidate validation: Coordinate, PlaceName (pure)     │  │
│   │                                                              │  │
│   │   ┌─ Core (WeatherCore) ───────────────────────────────────┐ │  │
│   │   │  Values: Coordinate, Place, Forecast, LoadState …      │ │  │
│   │   │  reduce() for Location / Places / Weather / Search     │ │  │
│   │   │  Rules: staleness, 1 km move, dedupe, windows, symbols │ │  │
│   │   │  View-state derivation: ScreenState = render(State)    │ │  │
│   │   │  Foundation only. No Date(), UUID(), sleep, print.     │ │  │
│   │   └────────────────────────────────────────────────────────┘ │  │
│   └──────────────────────────────────────────────────────────────┘  │
└─────────────────────────────────────────────────────────────────────┘
```

### 2.1 Module layout (enforced by SwiftPM)

Add a local package so the compiler enforces the dependency direction, and the core tests run with `swift test` in seconds without a simulator.

```
Packages/SimpleWeatherCore/         # local SwiftPM package (not "WeatherKit…", to avoid clashing with Apple)
├── Package.swift                   # swift-tools 6.0, .swiftLanguageMode(.v6)
├── Sources/
│   ├── WeatherCore/                # depends on: nothing (Foundation only)
│   │   ├── Architecture/           # Reduced, Feature
│   │   ├── Domain/                 # Coordinate, Place, Forecast, Condition, …
│   │   ├── Rules/                  # pure functions (staleness, distance, windows, …)
│   │   ├── Features/               # AppFeature, LocationFeature, PlacesFeature,
│   │   │                           # WeatherFeature, SearchFeature
│   │   ├── Presentation/           # ScreenState, render(), formatters, Palette enum
│   │   └── Boundary/               # WeatherSnapshot (plain value mirror of the WeatherKit
│   │                               # fields we use), Forecast(snapshot:) parser,
│   │                               # PlaceCandidate validation, BoundaryError
│   └── WeatherLive/                # depends on: WeatherCore; links WeatherKit, MapKit
│       ├── WeatherKitClient.swift  # WeatherService.shared → WeatherSnapshot (field copy only)
│       ├── PlaceSearchClient.swift # MKLocalSearch → MKMapItem → PlaceCandidate
│       ├── LocationClient.swift    # CLLocationManager → AsyncStream<LocationEvent>
│       ├── ReverseGeocoder.swift   # MapKit reverse geocoding → PlaceName?
│       ├── PlaceRepository.swift   # @ModelActor: SwiftData ⇄ Place values
│       └── AppEnvironment+Live.swift
└── Tests/
    ├── WeatherCoreTests/           # reducers, rules, parsers (hand-built WeatherSnapshots)
    └── WeatherLiveTests/           # repository with an in-memory container
```

The package has **no external dependencies** (D3: local package, decided).

`WeatherCore` must **not** import WeatherKit, SwiftUI, UIKit, CoreLocation, MapKit or SwiftData. Only `WeatherLive` and the app target do.

**Why a `WeatherSnapshot` mirror?** WeatherKit's `Weather`, `CurrentWeather`, `DayWeather` and `HourWeather` have no public initializers, so tests can't build them. `WeatherLive` copies just the fields the app uses into a plain `WeatherSnapshot` struct in the core: dates, `Measurement`s, the condition's raw value, the symbol name, precipitation chance and UV index. That copy holds no logic. All windowing, mapping and rules then run on `WeatherSnapshot`, which tests can build freely.

The app target (`SimpleWeather/`) shrinks to `App`, `Store`, views, and the mapping from `Palette` to `Color`.

### 2.2 Core primitives

As specified in the `swift-functional-architecture` reference:

```swift
public struct Reduced<State: Sendable, Effect: Sendable>: Sendable {
    public let state: State
    public let effects: [Effect]
}

public protocol Feature: Sendable {
    associatedtype State: Equatable & Sendable
    associatedtype Action: Sendable
    associatedtype Effect: Sendable & Equatable
    associatedtype Environment: Sendable
    static func reduce(_ state: State, _ action: Action) -> Reduced<State, Effect>      // PURE
    static func perform(_ effect: Effect, _ env: Environment) async -> [Action]         // IMPURE
}
```

**One extension the reference doesn't cover: long-lived event sources.** CoreLocation emits authorization and location events over time. `perform` returns once, so the Store also gets `run(subscription:)`. It consumes an `AsyncStream<Action>` (built in `WeatherLive` from `LocationClient.events`) for the Store's lifetime. This is still an effect owned by the shell, and reducers never see the stream.

### 2.3 Domain values (replace the current models in the core)

```swift
public struct Coordinate: Hashable, Sendable {           // validated: lat ∈ [-90,90], lon ∈ [-180,180]
    public let latitude: Double, longitude: Double
    public init?(latitude: Double, longitude: Double)
}

public struct Place: Identifiable, Hashable, Sendable {
    public enum Kind: Hashable, Sendable { case current, saved }
    public let id: PlaceID                               // generated by env.newID, not in init
    public let name: PlaceName
    public let coordinate: Coordinate
    public let kind: Kind
}

public struct PlaceName: Hashable, Sendable {           // replaces formatLocationName + title splitting
    public let locality: String?, region: String?, country: String?
    public var display: String                           // "Toronto, ON, Canada" / "Unknown Location"
    public var short: String                             // navigation title (first component)
}

public struct Forecast: Equatable, Sendable {
    public let current: CurrentConditions
    public let hourly: [HourSlot]                        // full series from the API
    public let daily: [DaySummary]
    public let timeZone: TimeZone
    public let fetchedAt: Date                           // supplied by the shell via the action
}
// HourSlot / DaySummary: `id` is the slot's Date, never UUID()

public enum Condition: Equatable, Sendable { case clear, partlyCloudy, cloudy, fog, drizzle, rain,
    freezingRain, snow, showers, thunderstorm, other(String) /* … */ }
    // parsed from WeatherKit's WeatherCondition raw value in the boundary;
    // the core never sees the WeatherKit enum

public enum LoadState<Value: Equatable & Sendable>: Equatable, Sendable {
    case idle, loading(previous: Value?), loaded(Value), failed(WeatherFetchError, previous: Value?)
}

public enum WeatherFetchError: Error, Equatable, Sendable {
    case offline, timedOut, noResults, throttled, malformed(BoundaryError)   // from URLError, MKError, WeatherKit errors
}
```

`Measurement<UnitTemperature>` and friends stay. They're Foundation value types.

### 2.4 Features

All `reduce` functions are pure. Time comes in on actions (`at: Date`), produced by the shell from `env.now()`.

#### `LocationFeature`

| State | `authorization: Authorization`, `fix: Coordinate?`, `fixSource: .cache/.device`, `isLocating`, `failure: LocationFailure?`, `pendingRequest: RequestID?` |
|---|---|
| Actions | `.launched(cached: CachedFix?, at:)`, `.authorizationChanged(_)`, `.fixReceived(Coordinate, at:)`, `.fixFailed(_)`, `.refreshRequested(at:)`, `.requestTimedOut(RequestID)` |
| Effects | `.requestAuthorization`, `.requestFix`, `.persistFix(Coordinate, at:)`, `.startTimeout(RequestID, seconds: 5)` |

Rules moved into the core as pure functions:

- `isStale(cachedAt:now:maxAge:)`, replacing `CachedLocation.isStale`.
- `isSignificantMove(from:to:threshold:)`, a haversine calculation replacing `CLLocation.distance` and the 1 km rule.
- The auth state machine currently in `locationManagerDidChangeAuthorization`.

The **5 s backoff polling loops** in `LocationTabView` and `LocationListView` disappear. A timeout is an effect that returns `.requestTimedOut(id)`, and the reducer ignores it if `id` is no longer pending.

#### `PlacesFeature`

| State | `saved: [Place]`, `current: Place?`, `selection: PlaceID?` |
|---|---|
| Actions | `.savedLoaded([Place])`, `.select(PlaceID)`, `.add(PlaceCandidate, id: PlaceID)`, `.remove(IndexSet)`, `.currentResolved(PlaceName?, Coordinate)` |
| Effects | `.loadSaved`, `.persistAdd(Place)`, `.persistRemove([PlaceID])`, `.reverseGeocode(Coordinate)` |

Pure rules:

- `isDuplicate(_:in:tolerance:)`: a new place within **1 km** of a saved place is a duplicate (**D4, decided**), using the same pure haversine function as the move rule. Today's exact `Double` equality lets near-identical results through.
- `defaultSelection(state)`: "current location wins on launch and foreground; fall back to the last current place".

#### `WeatherFeature`

| State | `forecasts: [Coordinate: LoadState<Forecast>]`, `inFlight: Set<Coordinate>` |
|---|---|
| Actions | `.requested(Coordinate, at: Date, force: Bool)`, `.loaded(Coordinate, Forecast)`, `.failed(Coordinate, WeatherFetchError)` |
| Effects | `.fetch(Coordinate)` |

- Stale-while-revalidate as a pure rule: `needsRefresh(forecast, now, maxAge: 30 min)`. Cached data stays visible as `.loading(previous:)`.
- In-flight dedupe: a second `.requested` for the same coordinate emits no effect. The current code fires duplicate WeatherKit calls (`getCurrentWeather` alone fetches current, daily *and* hourly, and the other two fetch them again: **6 calls per refresh**). The live client makes **one** `weather(for:including: .current, .hourly, .daily)` call per refresh, which also cuts WeatherKit quota use.
- Domain derivations, pure, taking `now` and `Calendar` as values:
  - `hourlyWindow(forecast, now:, calendar:) -> [HourSlot]`: from now to the end of the day, at most 12.
  - `dailyWindow(forecast, today:, calendar:) -> [DaySummary]`: 7 days.
  - `maxPrecipitationRestOfToday(…)`
  - `filledSymbol(for: Condition, isDay:)`

#### `SearchFeature`

| State | `query`, `results: [PlaceCandidate]`, `status: .idle/.searching(query)/.failed(msg)` |
|---|---|
| Actions | `.queryChanged`, `.submitted`, `.resultsLoaded(query:, [PlaceCandidate])`, `.failed(query:, _)` |
| Effects | `.search(String)` |

The reducer drops responses whose `query` no longer matches. This fixes the current race where a slow search overwrites a newer one.

#### `AppFeature` (root)

Composes the four above, plus `.splashElapsed`, `.scenePhaseBecameActive(at:)` and `.aboutToggled`. Cross-feature wiring is done by the reducer, not by `.onChange`. For example, `LocationFeature.fixReceived` → `PlacesFeature.reverseGeocode` and `WeatherFeature.requested`.

### 2.5 View state is derived, not computed in `body`

Replace the `if` ladder in `WeatherContentView` with one tested pure function:

```swift
public enum ScreenState: Equatable {
    case empty
    case locating
    case locationUnavailable(message: String)
    case loading(previous: ForecastViewData?)
    case noData
    case showing(ForecastViewData, isRefreshing: Bool)
}
public func render(_ app: AppFeature.State, now: Date, calendar: Calendar) -> ScreenState
```

`ForecastViewData` holds preformatted strings and `Palette` / `GradientStyle` **enums**: background gradient, icon tint, UV category, precipitation text, wind compass. The view maps those enums to `Color`. That moves `ContentView.backgroundGradient`, `CurrentWeatherView.iconColor` and `formatPrecipitation` into the core, testable without SwiftUI.

Views then only read `store.state` (or `render(...)`) and `send` actions. No `.onChange` that mutates state, and no `Task {}` in views except `.task { store.send(.appeared) }`.

### 2.6 Shell

**Store.** `@MainActor @Observable final class Store<F: Feature>`, as in the reference, plus `run(subscription:)`. The `@StateObject WeatherService` and the four environment-injected services go away. The app injects a single `Store<AppFeature>`.

**Environment.** All nondeterminism lives in one struct of closures:

```swift
public struct AppEnvironment: Sendable {
    var now: @Sendable () -> Date
    var calendar: @Sendable () -> Calendar
    var newPlaceID: @Sendable () -> PlaceID
    var sleep: @Sendable (Duration) async throws -> Void
    var fetchForecast: @Sendable (Coordinate) async throws(WeatherFetchError) -> Forecast
    var searchPlaces: @Sendable (String) async throws(WeatherFetchError) -> [PlaceCandidate]
    var reverseGeocode: @Sendable (Coordinate) async -> PlaceName?
    var loadSavedPlaces: @Sendable () async throws -> [Place]
    var savePlace: @Sendable (Place) async throws -> Void
    var deletePlaces: @Sendable ([PlaceID]) async throws -> Void
    var loadCachedFix: @Sendable () async -> CachedFix?
    var saveFix: @Sendable (CachedFix) async -> Void
    var requestAuthorization: @Sendable () async -> Void
    var requestFix: @Sendable () async -> Void
    var openSettings: @Sendable () async -> Void
}
extension AppEnvironment { static var unimplemented: Self }   // fails on any unstubbed call
```

**Weather through WeatherKit** (`WeatherLive/WeatherKitClient.swift`):

```swift
// fetchForecast:
let location = CLLocation(latitude: c.latitude, longitude: c.longitude)
let (current, hourly, daily) = try await WeatherService.shared
    .weather(for: location, including: .current, .hourly, .daily)       // one call, not six
let snapshot = WeatherSnapshot(current: current, hourly: hourly, daily: daily)  // field copy only
return try Forecast(snapshot: snapshot, timeZone: tz, fetchedAt: now())          // pure, in core
// WeatherError / URLError → WeatherFetchError via a pure `map(_:)` (unit tested)
```

The WeatherKit entitlement and the "Apple Weather" attribution in `AboutView` stay. Apple requires the attribution. Consider switching it to `WeatherService.shared.attribution` (the official mark and legal link), fetched as an effect.

**Place search through MapKit** (`WeatherLive/PlaceSearchClient.swift`, **D6**):

```swift
// searchPlaces:
let request = MKLocalSearch.Request()
request.naturalLanguageQuery = query
request.resultTypes = .address                                  // cities and addresses, not shops
let response = try await MKLocalSearch(request: request).start()
return response.mapItems.compactMap { item in                   // field copy only
    PlaceCandidate(name: item.name, locality: item.placemark.locality,
                   region: item.placemark.administrativeArea, country: item.placemark.country,
                   latitude: item.placemark.coordinate.latitude,
                   longitude: item.placemark.coordinate.longitude,
                   timeZone: item.timeZone)                     // failable init validates, in core
}
// MKError / URLError → WeatherFetchError via a pure `map(_:)` (unit tested)
```

No key, no token, no server, and no quota to track. `MKMapItem.timeZone` gives the place's time zone, which `Forecast` needs (see §6). The 10 s `withTimeout` task group in `GeocodingService` goes. A slow search is handled by the reducer dropping stale results, and the user can search again.

**Reverse geocoding** (current location → name) stays a system effect behind `reverseGeocode`. It uses `MKReverseGeocodingRequest` under `if #available(iOS 26, *)` and falls back to `CLGeocoder` (deprecated in iOS 26) on iOS 18. Raising the deployment target to iOS 26 would remove the fallback. It returns `PlaceName?` plus the time zone, and never throws into the core. A failure becomes the "Current Location" name, as today.

**Location.** `LocationClient` is the only `NSObject` / delegate class. It translates delegate callbacks into `LocationEvent` values on an `AsyncStream`. No state lives in it.

**Persistence.** `PlaceRepository` is a `@ModelActor actor` that owns its own `ModelContext` and converts `SavedLocation` (the `@Model`, unchanged) to and from `Place`. `@Model` classes never leave the actor. The `isCurrentLocation` column stays in the schema but is always `false`, which avoids a SwiftData migration. Drop it later with a `VersionedSchema` if wanted. The cached fix goes through the same actor, using `CachedLocation`.

---

## 3. Phased migration

Each phase ends with a building app (iPhone 16 simulator), green tests, and one commit. Old and new code coexist until phase 6 (strangler approach). Use the `green-green-refactor` skill for phases that move existing behaviour, and `red-green-refactor` for new behaviour (the reducers).

| # | Phase | Main work | Done when |
|---|---|---|---|
| 0 | **Baseline & scaffolding** | Run existing tests green. Delete dead `ContentView.swift`. Create `Packages/SimpleWeatherCore` with empty `WeatherCore` / `WeatherLive` targets and add them to the Xcode project. Add `Reduced`, `Feature`, `Store`. | App unchanged. `swift test` runs in the package. |
| 1 | **Values & pure rules** | Add the domain types from §2.3. Extract the rules into `WeatherCore/Rules` with Swift Testing parameterized tests: staleness, 1 km move, dedupe, place-name formatting, title, symbol mapping, hourly/daily windows, rest-of-day precipitation, gradient/tint/UV/precip formatting. Point existing services and views at these functions. Remove `id = UUID()` from forecast structs. | No `Date()` or `Calendar.current` in any rule. Coverage of `Rules/` is 90% or more. |
| 2 | **WeatherKit boundary** | Add `WeatherSnapshot` and the `Forecast(snapshot:)` parser, tested with hand-built snapshots (normal, empty hourly, past-only days, unknown condition). Add `WeatherKitClient` (one combined call) and the `WeatherFetchError` mapping. Swap `WeatherService` internals to call it. | One WeatherKit call per refresh. No windowing or mapping logic left in `WeatherService`. |
| 3 | **WeatherFeature + Store** | Write the `WeatherFeature` reducer test-first. Add `render()` → `ScreenState`. `WeatherContentView` reads `Store<AppFeature>` (weather slice only at first). Delete `WeatherService`. | `WeatherContentView` has no `Task.sleep`, no `if` ladder, and no service references. |
| 4 | **Location & Places** | Write `LocationFeature` and `PlacesFeature` test-first. Add the `LocationClient` stream subscription, `PlaceRepository` actor and `ReverseGeocoder`. Rewrite `LocationTabView` and `LocationListView` as thin views. Remove the reverse geocoding inside `CurrentWeatherView` (the name comes from `Place`). Delete `LocationManager`, `LocationStorage`, `LocationCache` and `GeocodingService`. | No polling loops or debounce sleeps in views. Startup, foreground and "use current location" flows are covered by reducer tests. |
| 5 | **Search via MapKit** | Add the failable `PlaceCandidate` init (coordinate and name validation) with tests. Add `PlaceSearchClient` on `MKLocalSearch` with the error mapping. Write `SearchFeature` test-first. `LocationSearchView` becomes thin. Delete `GeocodingService`. | A stale-response test passes. Search runs in the simulator smoke test. |
| 6 | **Hardening & cleanup** | Switch the app target to Swift 6 language mode with strict concurrency. Splash timer becomes an effect. Remove the remaining `print`s (or add an `env.log` effect). Run SwiftLint and SwiftFormat. Update `CLAUDE.md` (the project structure section is out of date: no watchOS target exists) and `README`. | Zero concurrency warnings. Every file in the app target is a view, `Store` or `App`. |

### Behaviour changes to call out in review

- **Artificial delays removed** (**D5, decided**). These go: the 2 s minimum loading spinner (dead code in `ContentView` anyway), the 1 s "wait for GPS" before refresh, and the 0.5 s settle delays on foreground. Refresh now waits for the actual fix event, or a 5 s timeout.
- **Weather data is unchanged** (still Apple Weather), but 6 WeatherKit calls per refresh become 1.
- **Search results** come from `MKLocalSearch` instead of `CLGeocoder.geocodeAddressString`. Both use Apple Maps data, but `MKLocalSearch` returns more matches for partial text, so the list may be longer.
- **Duplicates:** adding a place within 1 km of a saved one is now refused (D4).
- **"Today" windows** use the place's time zone instead of the device's (see §6).

---

## 4. Testing strategy

| Layer | Tool | What | Doubles |
|---|---|---|---|
| Rules & `render` | Swift Testing, parameterized, `swift test` | Fixed dates, fixed `Calendar(identifier: .gregorian)` with explicit `TimeZone`, edge cases: midnight, DST change, empty hourly | none |
| Reducers | Swift Testing | `reduce(state, action) == Reduced(expected, [effects])` for every transition, including stale timeout and stale search response | none (if a mock is needed, the logic is in the wrong layer) |
| Boundary parsers | Swift Testing; hand-built `WeatherSnapshot`s and `PlaceCandidate` inputs | snapshot → `Forecast`; candidate: valid / missing name / bad coordinates / no time zone | none |
| WeatherKit and MapKit clients | simulator smoke only | the field copies into `WeatherSnapshot` and `PlaceCandidate` (no logic, so no unit test) | — |
| `perform` | Swift Testing, async | each effect turns into the right actions, using `AppEnvironment.unimplemented` with stubbed closures | closure stubs only |
| Repository | `WeatherLiveTests` | in-memory `ModelContainer`: add, dedupe, delete, fix cache | none |
| Smoke | iPhone 16 simulator | launch → current location → search → add → switch → pull-to-refresh | — |

The existing `SimpleWeatherTests.swift` (LocationManager / LocationStorage / CachedLocation suites) is replaced suite by suite as each service is deleted. It isn't deleted up front.

---

## 5. Decisions (all made)

| ID | Decision | Outcome | Notes |
|---|---|---|---|
| **D1** | Weather source | ✅ Keep the **WeatherKit SDK** | Wrapped as an effect with a `WeatherSnapshot` boundary. Apple Weather attribution stays. |
| **D2** | Relay version pin | ✅ Tag `1.0.0` created on `publicfarley/relay` at `b80a056` | Relay is no longer used by this plan (see D6). The tag stays for future HTTP work. |
| **D3** | Where the pure core lives | ✅ **Local Swift package** `Packages/SimpleWeatherCore` | The compiler enforces imports. Core tests run with `swift test`, no simulator. |
| **D4** | Saved-place dedupe | ✅ **Within 1 km** | Same pure haversine function as the move rule. |
| **D5** | Fixed loading delays | ✅ **Remove all of them** | Refresh waits for the real fix, or a 5 s timeout. |
| **D6** | Place search | ✅ **MapKit `MKLocalSearch`, no Relay** | First party, no key, token, server or quota. The Apple Maps Server API would have needed a JWT-signing token server. |

---

## 6. Risks

- **Swift 6 strictness in the app target** (phase 6) may surface non-`Sendable` captures in views. Keeping all async work in `perform` keeps that surface small.
- **SwiftData from an actor:** `@ModelActor` contexts must not leak `@Model` instances. The repository API is value-only by design.
- **iOS 18.4 deployment target vs MapKit geocoding:** `MKReverseGeocodingRequest` needs iOS 26, so `CLGeocoder` stays as the iOS 18 fallback inside `ReverseGeocoder`. Raising the target to iOS 26 removes it.
- **Superseded searches are not cancelled:** `MKLocalSearch` keeps running when the user types a new query. The reducer drops the stale result. If that wastes too much, the effect can keep the `MKLocalSearch` and call `cancel()`.
- **Time zones:** forecasts for saved places in other zones must window "today" in *the place's* time zone (`Forecast.timeZone`), not the device's. Today's code uses `Calendar.current`, which is a latent bug. The new rules take a `Calendar` built for the forecast's zone. WeatherKit doesn't return a time zone, so `Place` stores one: from `MKMapItem.timeZone` for searched places, and from the reverse-geocoding result for the current location. Places saved before the migration have none, so fall back to the device zone and backfill it with a one-off reverse geocode.
- **WeatherKit quota:** it's billed per call. Going from 6 calls to 1 per refresh, plus the 30-minute stale-while-revalidate rule, lowers usage. Keep `needsRefresh` tested so a regression doesn't silently multiply calls.
