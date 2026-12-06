import CoreLocation
import Foundation
import WeatherCore

extension CLLocation {
    /// Validated core coordinate; nil for invalid values.
    var coreCoordinate: Coordinate? {
        Coordinate(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }
}

extension Measurement where UnitType == UnitTemperature {
    func roundedUp() -> Measurement<UnitTemperature> {
        let roundedValue = ceil(self.value)
        return Measurement(value: roundedValue, unit: self.unit)
    }
}
