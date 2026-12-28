# Simple Weather

A small weather app for iPhone and iPad, built with SwiftUI, WeatherKit, MapKit and Metal. The
forecast sits over a live background that shows the place's weather, time of day and kind of scenery.
Saved places and the last location fix are kept in a JSON file.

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
├── SimpleWeatherApp.swift          # App entry; owns the Store and the SceneryLibrary, starts shared work
├── Views/                          # SwiftUI views; render Store state, dispatch actions
├── Scenery/                        # Metal background: shaders, renderer, scenery images, world map
├── Models/                         # Display-model mappings
└── Services/                       # PlaceStore (actor, JSON file), LiveEnvironment
SimpleWeatherTests/                 # App-target tests (display mapping, place store, layout, background)
Packages/SimpleWeatherCore/         # Local Swift package
├── Sources/WeatherCore/            # Pure core: no WeatherKit/CoreLocation/MapKit/SwiftUI
│   ├── Domain/                     # Value types (Coordinate, Place, Forecast, ...)
│   ├── Rules/                      # Pure functions (staleness, windows, formatting, ...)
│   ├── Scene/                      # What the background shows: sun, weather look, scenery, motion
│   ├── Features/                   # Reducers: Weather, Location, Places, Search, App; WindowState, ScreenState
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

### Weather background

- `WeatherCore/Scene` turns the weather, place and time into one plain value, `SceneValues`. The
  shaders read only that and the clock, so what to show is pure and tested.
- `Biome` picks one of five kinds of scenery (coast, mountains, desert, city, prairie) by looking the
  coordinate up in a world map in the app. It works offline. The scenery is generic, not the real place.
- `SceneryLibrary` loads the scenery of every saved place ahead of time and shares it between places.
  Mountains and the city hold about 69 MB each and the others about 29 MB (twice that before A15 and M2), and scenery not in use is released when memory runs low.
- `BackgroundRenderer` draws the sky, clouds, land, rain, snow and lightning. `WeatherBackground`
  cross-fades from one scene to the next.
- It runs at 30 fps, shows a still for Reduce Motion and Low Power Mode, and stops when the app isn't
  active. If it can't draw, the forecast keeps its plain look.

To see any weather, scenery and hour, open About, then Preview Every Background.

### Layout

Compact widths (iPhone, narrow iPad windows) show the weather in a stack with Locations as a sheet.
Regular widths show Locations as a clear sidebar beside the weather, with one background behind both.
The forecast switches to two columns when the pane is at least 640 pt wide, and stays in one column at
accessibility text sizes. About always takes the full window.

### Windows and the menu bar

On iPad the app can have several windows. One `Store` serves them all: forecasts, saved places and the
location are shared, while `WindowState` holds what each window has of its own (the place it shows and its
search). Actions about one window carry its `WindowID`. Work the whole app shares starts in
`SimpleWeatherApp.init`, not in a window, so closing a window never stops it.

A window opens on My Location, or on the chosen place with Open in New Window. Coming back to the app keeps
each window's place and refetches only stale weather. After a full quit, every window starts on My Location.

The menu bar acts on the focused window, which publishes a `FocusedWeatherWindow`. The menus must read
nothing else: a change rebuilds them, and an open menu that is rebuilt loses the person's choice.

| Shortcut | Action |
|---|---|
| ⌘N | New window |
| ⇧⌘N | Add a place |
| ⌘R | Refresh |
| ⌘I | About |
| ⌃⌘S | Show or hide the sidebar |
| ⌘0 | My Location |
| ⌘1 to ⌘9 | Saved places, in sidebar order |

There is no watchOS target yet; the core package already builds for watchOS.

## Tests

Swift Testing throughout.

```bash
# Core package
cd Packages/SimpleWeatherCore && swift test
```

App-target tests run from Xcode (Cmd+U) on an iPhone or iPad, or a simulator. The background tests draw
stills and compare them with reference pictures.

## Code style

SwiftLint (`.swiftlint.yml`) and SwiftFormat (`.swiftformat`) are configured at the repo root:

```bash
swiftlint lint
swiftformat .
```

See `CONTRIBUTING.md` for the engineering rules every change follows.
