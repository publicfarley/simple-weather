import CoreLocation
import Foundation
import SwiftData
import WeatherCore

@Model
final class CachedLocation {
    var latitude: CLLocationDegrees
    var longitude: CLLocationDegrees
    var timestamp: Date
    
    var location: CLLocation {
        CLLocation(latitude: latitude, longitude: longitude)
    }
    
    init(location: CLLocation) {
        self.latitude = location.coordinate.latitude
        self.longitude = location.coordinate.longitude
        self.timestamp = Date()
    }
    
    var isStale: Bool {
        Staleness.isStale(cachedAt: timestamp, now: Date(), maxAge: Staleness.locationMaxAge)
    }
}