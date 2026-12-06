//
//  SimpleWeatherApp.swift
//  SimpleWeather
//
//  Created by Farley Caesar on 2025-05-26.
//

import SwiftUI
import SwiftData
import WeatherCore
import WeatherLive

@main
struct SimpleWeatherApp: App {
    @State private var isShowingSplash = true
    
    let container: ModelContainer
    @State private var weatherStore: Store<AppFeature>
    @State private var geocodingService = GeocodingService()
    private let locationEvents: AsyncStream<AppFeature.Action>

    init() {
        let container: ModelContainer
        do {
            container = try ModelContainer(for: SavedLocation.self, CachedLocation.self)
        } catch {
            fatalError("Failed to configure SwiftData container: \(error)")
        }
        self.container = container
        let live = LiveDependencies(container: container)
        _weatherStore = State(initialValue: Store<AppFeature>(initial: .init(), environment: live.environment))
        locationEvents = live.locationEvents
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if isShowingSplash {
                    SplashScreenView()
                        .onAppear {
                            // Dismiss splash screen after 3 seconds
                            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
                                withAnimation(.easeInOut(duration: 0.5)) {
                                    isShowingSplash = false
                                }
                            }
                        }
                } else {
                    LocationTabView()
                        .environment(geocodingService)
                }
            }
            .environment(weatherStore)
            .task {
                weatherStore.dispatch(.appLaunched(at: Date()))
                await weatherStore.run(subscription: locationEvents)
            }
        }
        .modelContainer(container)
    }
}
