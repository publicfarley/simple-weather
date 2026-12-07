import Foundation
import MapKit
import WeatherCore

extension SearchEnvironment {
    /// `MKLocalSearch`-backed place search, restricted to address results (cities, regions).
    public static func mapKit() -> @Sendable (String) async throws -> [PlaceCandidate] {
        { query in
            let request = MKLocalSearch.Request()
            request.naturalLanguageQuery = query
            request.resultTypes = .address
            do {
                let response = try await MKLocalSearch(request: request).start()
                return response.mapItems.compactMap(PlaceCandidate.init(mapItem:))
            } catch let error as MKError {
                if error.code == .placemarkNotFound { return [] }
                throw WeatherFetchError(mapKit: error.code)
            } catch {
                throw WeatherFetchError(mapping: error)
            }
        }
    }
}

extension WeatherFetchError {
    init(mapKit code: MKError.Code) {
        switch code {
        case .loadingThrottled: self = .throttled
        case .serverFailure: self = .offline
        case .placemarkNotFound: self = .noResults
        default: self = .malformed("MKError \(code.rawValue)")
        }
    }
}

extension PlaceCandidate {
    /// Copies the map item's address parts into a `PlaceName`, then parses at the boundary.
    /// The item's own name comes first: for some cities the address's city name includes a
    /// borough ("Southwark, London" for a "London" result).
    init?(mapItem: MKMapItem) {
        let address = mapItem.addressRepresentations
        let name = PlaceName(
            locality: mapItem.name ?? address?.cityName, country: address?.regionName
        ).display
        let coordinate = mapItem.location.coordinate
        self.init(name: name, latitude: coordinate.latitude, longitude: coordinate.longitude,
                  timeZone: mapItem.timeZone)
    }
}
