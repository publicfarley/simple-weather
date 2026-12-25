import Foundation

/// All the shell's capabilities, grouped by feature.
public struct AppEnvironment: Sendable {
    public var weather: WeatherEnvironment
    public var location: LocationEnvironment
    public var places: PlacesEnvironment
    public var search: SearchEnvironment

    public init(weather: WeatherEnvironment, location: LocationEnvironment, places: PlacesEnvironment,
                search: SearchEnvironment) {
        self.search = search
        self.weather = weather
        self.location = location
        self.places = places
    }
}

/// Root feature. It composes weather, location and places, and owns the wiring between them:
/// a new fix becomes the current place, and a change of the place a window shows loads its weather.
public enum AppFeature: Feature {
    public struct State: Equatable, Sendable {
        public var weather = WeatherFeature.State()
        public var location = LocationFeature.State()
        public var places = PlacesFeature.State()
        public var windows: [WindowID: WindowState] = [:]
        public var summaries = SummariesFeature.State()
        public var isSplashVisible = true
        /// The time of the latest action that carried one; used for wired weather requests.
        public var clock = Date.distantPast
        public init() {}
    }

    public enum Action: Sendable {
        case weather(WeatherFeature.Action)
        case location(LocationFeature.Action)
        case places(PlacesFeature.Action)
        case search(SearchFeature.Action, in: WindowID)
        case summaries(SummariesFeature.Action)
        case appLaunched(at: Date)
        /// `showing`: the place to open on; nil is My Location.
        case windowOpened(WindowID, showing: PlaceID?, at: Date)
        case windowClosed(WindowID)
        case scenePhaseBecameActive(in: WindowID, at: Date)
        case selected(PlaceID, in: WindowID, at: Date)
        case useCurrentLocationTapped(in: WindowID, at: Date)
        case refreshRequested(in: WindowID, at: Date)
        /// A place was picked from this window's search results.
        case addPlace(PlaceCandidate, id: PlaceID, in: WindowID)
        case splashTimerFinished
        /// The Locations sheet appeared: load card summaries for every place that needs one.
        case locationsOpened(at: Date)
    }

    public enum Effect: Equatable, Sendable {
        case weather(WeatherFeature.Effect)
        case location(LocationFeature.Effect)
        case places(PlacesFeature.Effect)
        case search(SearchFeature.Effect, in: WindowID)
        case summaries(SummariesFeature.Effect)
        case startSplashTimer(seconds: Int)
    }

    public typealias Environment = AppEnvironment

    public static func reduce(_ state: State, _ action: Action) -> Reduced<State, Effect> {
        // A late action, such as a search reply, must not bring a closed window back.
        if let window = action.window, state.windows[window] == nil { return Reduced(state) }

        var s = state
        var effects: [Effect] = []
        var weatherRequest: (window: WindowID, force: Bool)?

        func weather(_ a: WeatherFeature.Action) {
            let r = WeatherFeature.reduce(s.weather, a); s.weather = r.state; effects += r.effects.map(Effect.weather)
        }
        func location(_ a: LocationFeature.Action) {
            let r = LocationFeature.reduce(s.location, a); s.location = r.state; effects += r.effects.map(Effect.location)
        }
        func places(_ a: PlacesFeature.Action) {
            let r = PlacesFeature.reduce(s.places, a); s.places = r.state; effects += r.effects.map(Effect.places)
        }

        func search(_ a: SearchFeature.Action, in id: WindowID) {
            guard let window = s.windows[id] else { return }
            let r = SearchFeature.reduce(window.search, a); s.windows[id]?.search = r.state
            effects += r.effects.map { .search($0, in: id) }
        }
        func summaries(_ a: SummariesFeature.Action) {
            let r = SummariesFeature.reduce(s.summaries, a); s.summaries = r.state
            effects += r.effects.map(Effect.summaries)
        }

        switch action {
        case let .weather(a): weather(a)
        case let .location(a):
            if case let .fixReceived(_, at) = a { s.clock = at }
            location(a)
            if case .fixReceived = a, s.location.fix == state.location.fix { places(.currentCoordinateConfirmed) }
        case let .places(a): places(a)
        case let .search(a, id): search(a, in: id)
        case let .addPlace(candidate, placeID, id):
            places(.add(candidate, id: placeID))
            search(.reset, in: id)
        case let .summaries(a): summaries(a)
        case let .locationsOpened(at):
            s.clock = at
            summaries(.requested(s.coordinatesNeedingSummaries(now: at), at: at))
        case let .appLaunched(at):
            s.clock = at
            effects.append(.startSplashTimer(seconds: 3))
            location(.launched)
            places(.launched)
        case let .windowOpened(id, place, at):
            s.clock = at
            // The view can report the same window again; it keeps its place.
            if s.windows[id] == nil { s.windows[id] = WindowState(selection: place) }
        case let .windowClosed(id):
            s.windows[id] = nil
        case let .scenePhaseBecameActive(id, at):
            s.clock = at
            location(.refreshRequested)
            weatherRequest = (id, force: false)
        case let .selected(place, id, at):
            s.clock = at
            if s.places.contains(place) { s.windows[id]?.selection = place }
        case let .useCurrentLocationTapped(id, at):
            s.clock = at
            location(.refreshRequested)
            if let current = s.places.current { s.windows[id]?.selection = current.id }
        case .splashTimerFinished:
            s.isSplashVisible = false
        case let .refreshRequested(id, at):
            s.clock = at
            location(.refreshRequested)
            weatherRequest = (id, force: true)
        }

        if let fix = s.location.fix, fix != state.location.fix { places(.currentCoordinateChanged(fix)) }

        for (id, window) in s.windows {
            // The place may just have been removed.
            if let selection = window.selection, !s.places.contains(selection) { s.windows[id]?.selection = nil }
        }
        // `WeatherFeature` ignores a second request for a coordinate that is loading or fresh.
        for id in s.orderedWindows {
            guard let coordinate = s.place(in: id)?.coordinate else { continue }
            let force = weatherRequest?.window == id ? weatherRequest?.force : nil
            if coordinate != state.place(in: id)?.coordinate || force != nil {
                weather(.requested(coordinate, at: s.clock, force: force ?? false))
            }
        }
        return Reduced(s, effects: effects)
    }

    public static func perform(_ effect: Effect, _ env: Environment) async -> [Action] {
        switch effect {
        case let .weather(e): return await WeatherFeature.perform(e, env.weather).map(Action.weather)
        case let .location(e): return await LocationFeature.perform(e, env.location).map(Action.location)
        case let .places(e): return await PlacesFeature.perform(e, env.places).map(Action.places)
        case let .search(e, id): return await SearchFeature.perform(e, env.search).map { .search($0, in: id) }
        case let .summaries(e): return await SummariesFeature.perform(e, env.weather).map(Action.summaries)
        case let .startSplashTimer(seconds):
            do { try await env.location.sleep(.seconds(seconds)) } catch { return [] }
            return [.splashTimerFinished]
        }
    }
}

extension AppFeature.Action {
    /// The open window this action needs. Adding a place doesn't: the place is saved even if its window has closed.
    fileprivate var window: WindowID? {
        switch self {
        case let .search(_, id), let .windowClosed(id), let .scenePhaseBecameActive(id, _), let .selected(_, id, _),
             let .useCurrentLocationTapped(id, _), let .refreshRequested(id, _): id
        case .weather, .location, .places, .summaries, .appLaunched, .windowOpened, .addPlace, .splashTimerFinished,
             .locationsOpened: nil
        }
    }
}

extension AppFeature.State {
    /// In a fixed order, so the same state always gives the same effects.
    fileprivate var orderedWindows: [WindowID] {
        windows.keys.sorted { $0.rawValue.uuidString < $1.rawValue.uuidString }
    }

    /// The place this window shows. Nil when it isn't open or no place is known yet.
    public func place(in window: WindowID) -> Place? {
        windows[window].flatMap { places.place(for: $0.selection) }
    }

    /// Every place's coordinate, those on screen first.
    public var coordinates: [Coordinate] {
        var seen = Set<Coordinate>()
        return (orderedWindows.compactMap { place(in: $0) } + places.all).map(\.coordinate).filter { seen.insert($0).inserted }
    }

    /// True while the forecast of this window's place is being fetched; pull-to-refresh waits on it.
    public func isLoadingWeather(in window: WindowID) -> Bool {
        place(in: window).map { weather.inFlight.contains($0.coordinate) } ?? false
    }

    /// Every place's coordinate, current first, except those whose full forecast is fresh or loading:
    /// their cards reuse it.
    func coordinatesNeedingSummaries(now: Date) -> [Coordinate] {
        var seen = Set<Coordinate>()
        return places.all.map(\.coordinate).filter { coordinate in
            guard seen.insert(coordinate).inserted, !weather.inFlight.contains(coordinate) else { return false }
            guard case let .loaded(forecast) = weather.forecasts[coordinate] else { return true }
            return Staleness.needsRefresh(fetchedAt: forecast.fetchedAt, now: now)
        }
    }

    /// The weather to draw behind this window's place. While its forecast loads, the card's summary
    /// stands in, so the background doesn't wait for it.
    public func backgroundWeather(in window: WindowID) -> SceneWeather? {
        guard let coordinate = place(in: window)?.coordinate else { return nil }
        switch weather.forecasts[coordinate] ?? .idle {
        case let .loaded(forecast), let .loading(.some(forecast)), let .failed(_, .some(forecast)): return forecast.current.scene
        case .idle, .loading(.none): return summaries.summaries[coordinate]?.value?.scene
        case .failed(_, .none): return nil
        }
    }

    /// What a location card shows: from the full forecast when it is at least as new as the summary,
    /// otherwise the summary's own state.
    public func cardSummary(for coordinate: Coordinate, now: Date) -> LoadState<WeatherSummary> {
        let summary = summaries.summaries[coordinate]
        if let forecastState = weather.forecasts[coordinate], let forecast = forecastState.value,
           summary?.value.map({ forecast.fetchedAt >= $0.fetchedAt }) ?? true {
            return forecastState.map { WeatherSummary(forecast: $0, now: now) }
        }
        return summary ?? .idle
    }
}
