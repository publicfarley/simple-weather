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
            .task {
                weatherStore.dispatch(.appLaunched(at: Date()))
                await weatherStore.run(subscription: locationEvents)
            }
        }
    }
}
