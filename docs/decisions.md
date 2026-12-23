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
| Small location changes | A fix within 1 km of the kept one keeps the old coordinate | Location drifts a little on every fix, and each new coordinate meant a new WeatherKit call. A move over 1 km replaces it. |
| Several windows | One shared `Store`; each window's place and search in `WindowState` | Windows are independent, but a forecast is fetched once and a saved place appears everywhere. |
| Place shown at launch | My Location in every window after a full quit; otherwise the window's own place | The system restores windows after a quit, so `WindowRequest` records which launch it came from. Within a launch, a window the system unloaded returns to its place. |
| Menu bar data | Only `FocusedWeatherWindow`, never the `Store` | Reading the store rebuilt the menus on every state change, and an open menu then dropped the choice made in it. |
| "Today" windows | The place's time zone | `Place` stores a time zone (from `MKMapItem.timeZone`, or reverse geocoding for the current location), so daily and hourly windows are correct for places in other zones. |
| Persistence | One JSON file behind the `PlaceStore` actor | Replaced SwiftData in 2.0: plain values in and out, and no `@Model` objects to keep off the main actor. Rows that fail validation are dropped, and an unreadable file counts as empty. No migration from the old SwiftData store. |
| Live background | Metal, drawn in passes by `BackgroundRenderer` | System frameworks only, so no web view or 3D library. `SceneValues` in the core is the one value the shaders read, so what to show is pure and tested; `MetalBackgroundView` is the app's only UIKit wrapper. If scenery can't load or drawing fails, the forecast returns to its plain look. |
| Scenery | Five baked pictures, picked from a world map by coordinates | Coast, mountains, desert, city and prairie are relit live for the sun and weather, so one picture serves every hour. |
| Background power use | 30 fps, clouds at half size, mist at quarter size | Clouds and misted glass are soft, so the smaller size doesn't show. It draws one still for Reduce Motion and Low Power Mode, and nothing when the app isn't active. |
| Lightning | At most one soft double pulse every 7 seconds | It must never strobe. Stills never show it. |
| Card text contrast | White with a soft shadow on a 10% black tint, no blur, no automatic correction | Fully clear cards were hard to read over some weather. Blur would hide the scenery and cost power. Automatic correction was tried and was too strong. |
| Showing a background | Each new scene is drawn out of sight, then cross-fades in | `WeatherBackground` keeps one layer per scene. The covered layer is paused, so a fade doesn't cost twice the power. While a forecast loads, the location card's summary supplies the weather, so the background needn't wait. |
| Preparing backgrounds | `SceneryLibrary` loads the scenery of every place in advance, not a finished picture per place | Decoding scenery takes seconds and drawing it takes milliseconds, and a finished picture would go stale as the sun moves. Each kind of scenery holds about 57 MB of GPU memory, so it is shared between places and released when memory runs low. |
| Background preview | In About, in every build | Shows any weather, scenery and hour on request, since waiting for real weather isn't practical. |
| Choosing scenery | The first match wins: city of 5 million or more, desert climate, city over 1.5 million in mountains, mountains, coast, city over 500,000, prairie | Looked up in a world map of 0.1° cells (about 11 km). It matched 60 of 70 places labelled by hand. Queenstown and Lhasa are known misses: the source data has no mountains there. |
| Image and map sources | Listed here, not credited in the app | The app is for personal use. Scenery: Poly Haven and ambientCG (CC0), and Terrain Tiles on AWS (USGS elevation). Map: Natural Earth (public domain) and the Köppen-Geiger climate map of Beck et al. (2023), Scientific Data 10, 724. If the app is ever distributed, check the licences of the climate map and elevation tiles, and credit them. |
| Browser prototype | Deleted once the look was approved | It held the Three.js original, the tools that build the scenery and world map, and the way to capture test references. To change any of those, restore it with `git checkout 0493462 -- prototypes/weather-backgrounds`. |
