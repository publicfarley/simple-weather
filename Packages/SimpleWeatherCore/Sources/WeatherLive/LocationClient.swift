import CoreLocation
import Foundation
import MapKit
import WeatherCore

/// The only delegate class. It turns CoreLocation callbacks into `LocationFeature` actions on a
/// stream and keeps no state of its own.
@MainActor
public final class LocationClient: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    public let events: AsyncStream<LocationFeature.Action>
    private let continuation: AsyncStream<LocationFeature.Action>.Continuation

    public override init() {
        (events, continuation) = AsyncStream<LocationFeature.Action>.makeStream()
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = kCLDistanceFilterNone
    }

    /// Asks the user once; if already decided, the authorization event drives the rest.
    public func requestAuthorization() {
        #if os(iOS) || os(watchOS)
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        #endif
    }

    public func requestFix() { manager.requestLocation() }

    nonisolated public func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let last = locations.last else { return }
        if let coordinate = Coordinate(latitude: last.coordinate.latitude, longitude: last.coordinate.longitude) {
            continuation.yield(.fixReceived(coordinate, at: Date()))
        } else {
            continuation.yield(.fixFailed("The location service returned an invalid coordinate."))
        }
    }

    nonisolated public func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        continuation.yield(.fixFailed(error.localizedDescription))
    }

    nonisolated public func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        continuation.yield(.authorizationChanged(Self.map(manager.authorizationStatus)))
    }

    nonisolated static func map(_ status: CLAuthorizationStatus) -> LocationFeature.Authorization {
        switch status {
        case .authorizedAlways, .authorizedWhenInUse: .authorized
        case .denied, .restricted: .denied
        default: .notDetermined
        }
    }
}

/// Reverse geocoding: the display name and time zone for a coordinate. Returns nil when the lookup
/// finds nothing; either field is nil when that part is unknown.
public func reverseGeocode(_ coordinate: Coordinate) async -> GeocodedPlace? {
    let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
    guard let request = MKReverseGeocodingRequest(location: location),
          let item = try? await request.mapItems.first
    else { return nil }
    let address = item.addressRepresentations
    let parts = PlaceName(locality: address?.cityName, country: address?.regionName)
    let name = parts.locality != nil || parts.country != nil ? parts.display : nil
    guard name != nil || item.timeZone != nil else { return nil }
    return GeocodedPlace(name: name, timeZone: item.timeZone)
}
