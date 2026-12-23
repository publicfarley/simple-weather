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
    @State private var scenery = SceneryLibrary()
    private let locationEvents: AsyncStream<AppFeature.Action>

    init() {
        let live = LiveDependencies()
        _weatherStore = State(initialValue: Store<AppFeature>(initial: .init(), environment: live.environment))
        locationEvents = live.locationEvents
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if weatherStore.state.isSplashVisible {
                    SplashScreenView()
                } else {
                    LocationTabView()
                }
            }
            .animation(.easeInOut(duration: 0.5), value: weatherStore.state.isSplashVisible)
            .environment(weatherStore)
            .environment(scenery)
            // Starts behind the splash screen, and again when a place is added, removed or chosen.
            .task(id: weatherStore.state.places.coordinates) { await scenery.prepare(for: weatherStore.state.places.coordinates) }
            .task { await scenery.releaseOnMemoryWarnings() }
            .task {
                weatherStore.dispatch(.appLaunched(at: Date()))
                await weatherStore.run(subscription: locationEvents)
            }
        }
    }
}
