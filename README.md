# Simple Weather

A small iOS weather app (SwiftUI, WeatherKit, MapKit; saved places are kept in a JSON file).

## Architecture

Functional core, imperative shell. The logic lives in the `WeatherCore` Swift package as pure
reducers and rules; `WeatherLive` holds the WeatherKit, CoreLocation and MapKit adapters; the app
target contains only views and wiring. See `docs/fcis-migration-plan.md` and `CLAUDE.md`.

## Tests

```bash
cd Packages/SimpleWeatherCore && swift test
```

App tests run from Xcode (Cmd+U) on an iPhone simulator.
