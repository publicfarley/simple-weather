# Simple Weather

A small weather app for iPhone and iPad, built with SwiftUI, WeatherKit and MapKit. Saved places
and the last location fix are kept in a JSON file.

## Requirements

- Xcode with the iOS 27 SDK
- iOS / iPadOS 27.0+ (the core package also builds for macOS 27 and watchOS 27)
- Swift 6 language mode (strict concurrency)
- A WeatherKit-enabled signing team to fetch live weather

No third-party dependencies: system frameworks only.

## Getting started

1. Clone the repository.
2. Open `SimpleWeather.xcodeproj`. The local `SimpleWeatherCore` package resolves automatically.
3. Pick the shared `SimpleWeather` scheme and an iPhone or iPad simulator, then build and run.

## Architecture

Functional core, imperative shell, with Redux-style unidirectional flow:
State → View → Action → Reducer → State. Key decisions are recorded in `docs/decisions.md`.

```
SimpleWeather/                      # iOS app target: views, App, and wiring only
├── SimpleWeatherApp.swift          # App entry; owns the Store
├── Views/                          # SwiftUI views; render Store state, dispatch actions
├── Models/                         # Display-model mappings
└── Services/                       # PlaceStore (actor, JSON file), LiveEnvironment
SimpleWeatherTests/                 # App-target tests (display mapping, place store, layout)
Packages/SimpleWeatherCore/         # Local Swift package
├── Sources/WeatherCore/            # Pure core: no WeatherKit/CoreLocation/MapKit/SwiftUI
│   ├── Domain/                     # Value types (Coordinate, Place, Forecast, ...)
│   ├── Rules/                      # Pure functions (staleness, windows, formatting, ...)
│   ├── Features/                   # Reducers: Weather, Location, Places, Search, App, ScreenState
│   └── Feature.swift, Reduced.swift, Store.swift
├── Sources/WeatherLive/            # Adapters: WeatherKit, CoreLocation, MapKit
└── Tests/WeatherCoreTests/         # Swift Testing suites
```

### Feature pattern

- `reduce(state, action) -> Reduced<State, Effect>` is pure: no clock, I/O or randomness.
  Effects are returned as values, not performed.
- `perform(effect, env) async -> [Action]` is the only impure part. Capabilities come from the
  `Environment` value, so tests swap them without mocks in the core.
- Time and `Calendar` are passed in as values. Responses carry the request they answer, so stale
  ones are dropped.

### Persistence

Saved places and the cached location fix live in one JSON file behind the `PlaceStore` actor.
File contents are parsed into domain values at the boundary; rows that fail validation are dropped,
and an unreadable file counts as empty.

### Layout

Compact widths (iPhone, narrow iPad windows) show the weather in a stack with Locations as a sheet.
Regular widths show Locations as a sidebar beside the weather; the forecast switches to two columns
when the pane is at least 700 pt wide. About always takes the full window.

There is no watchOS target yet; the core package already builds for watchOS.

## Tests

Swift Testing throughout.

```bash
# Core package
cd Packages/SimpleWeatherCore && swift test
```

App-target tests run from Xcode (Cmd+U) on an iPhone or iPad simulator.

## Code style

SwiftLint (`.swiftlint.yml`) and SwiftFormat (`.swiftformat`) are configured at the repo root:

```bash
swiftlint lint
swiftformat .
```

See `CONTRIBUTING.md` for the engineering rules every change follows.
