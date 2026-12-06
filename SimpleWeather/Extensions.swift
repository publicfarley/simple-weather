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
        // Adding zero turns -0.0 (from ceil of a small negative) into 0.0, so it never shows as "-0°".
        let roundedValue = ceil(self.value) + 0.0
        return Measurement(value: roundedValue, unit: self.unit)
    }
}
