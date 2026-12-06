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
    /// Copies the placemark's name parts into a `PlaceName`, then parses at the boundary.
    init?(mapItem: MKMapItem) {
        let p = mapItem.placemark
        let name = PlaceName(
            locality: p.locality ?? mapItem.name, region: p.administrativeArea, country: p.country
        ).display
        self.init(name: name, latitude: p.coordinate.latitude, longitude: p.coordinate.longitude)
    }
}
