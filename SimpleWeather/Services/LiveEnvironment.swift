import Foundation
import SwiftData
import WeatherCore
import WeatherLive

/// Wires the real clients into the environment the Store runs effects against.
@MainActor
struct LiveDependencies {
    let environment: AppEnvironment
    /// CoreLocation events; the Store consumes them for its lifetime.
    let locationEvents: AsyncStream<AppFeature.Action>

    init(container: ModelContainer) {
        let repository = PlaceRepository(modelContainer: container)
        let location = LocationClient()
        let now: @Sendable () -> Date = { Date() }

        environment = AppEnvironment(
            weather: WeatherEnvironment(client: .weatherKit(), now: now),
            location: LocationEnvironment(
                now: now,
                requestAuthorization: { await location.requestAuthorization() },
                requestFix: { await location.requestFix() },
                loadCachedFix: { try? await repository.loadFix() },
                saveFix: { try? await repository.saveFix($0) },
                sleep: { try await Task.sleep(for: $0) }
            ),
            places: PlacesEnvironment(
                loadSavedPlaces: { try await repository.loadSaved() },
                savePlace: { try await repository.add($0) },
                deletePlaces: { try await repository.remove($0) },
                saveTimeZone: { try await repository.setTimeZone($1, for: $0) },
                reverseGeocode: { await WeatherLive.reverseGeocode($0) }
            ),
            search: SearchEnvironment(search: SearchEnvironment.mapKit())
        )
        let events = location.events
        locationEvents = AsyncStream { continuation in
            let task = Task {
                for await action in events { continuation.yield(.location(action)) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

#if DEBUG
extension AppEnvironment {
    /// Inert capabilities for previews: nothing touches the network, the device or the disk.
    static var preview: AppEnvironment {
        AppEnvironment(
            weather: WeatherEnvironment(client: WeatherClient { _ in throw WeatherFetchError.offline }, now: { Date() }),
            location: LocationEnvironment(
                now: { Date() }, requestAuthorization: {}, requestFix: {}, loadCachedFix: { nil },
                saveFix: { _ in }, sleep: { _ in }
            ),
            places: PlacesEnvironment(
                loadSavedPlaces: { [] }, savePlace: { _ in }, deletePlaces: { _ in }, saveTimeZone: { _, _ in },
                reverseGeocode: { _ in nil }
            ),
            search: SearchEnvironment(search: { _ in [] })
        )
    }
}
#endif
