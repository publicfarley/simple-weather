//
//  SimpleWeatherApp.swift
//  SimpleWeather
//
//  Created by Farley Caesar on 2025-05-26.
//

import SwiftUI
import WeatherCore
import WeatherLive

@main
struct SimpleWeatherApp: App {
    @State private var weatherStore: Store<AppFeature>
    @State private var scenery: SceneryLibrary

    /// Starts the work the whole app shares, once. In a window it would start again with each new one and stop
    /// when that window closes.
    init() {
        let live = LiveDependencies()
        let store = Store<AppFeature>(initial: .init(), environment: live.environment)
        let scenery = SceneryLibrary()
        _weatherStore = State(initialValue: store)
        _scenery = State(initialValue: scenery)
        store.dispatch(.appLaunched(at: Date()))
        Task { await store.run(subscription: live.locationEvents) }
        Task { await scenery.releaseOnMemoryWarnings() }
    }

    var body: some Scene {
        WindowGroup(for: WindowRequest.self) { $request in
            WindowRootView(request: $request)
                .environment(weatherStore)
                .environment(scenery)
        }
        .commands { AppCommands() }
    }
}
