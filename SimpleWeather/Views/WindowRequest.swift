import Foundation
import WeatherCore

/// The value the system keeps for each window: which place it shows. A DTO, so `PlaceID` stays free of `Codable`.
struct WindowRequest: Codable, Hashable {
    /// Identifies this run of the app.
    static let thisLaunch = UUID()

    /// Unique, because the system brings an old window forward when asked for an equal value.
    let id: UUID
    let launch: UUID
    let place: UUID?

    init(id: UUID = UUID(), launch: UUID = Self.thisLaunch, place: PlaceID?) {
        self.id = id
        self.launch = launch
        self.place = place?.rawValue
    }

    /// The system also restores windows after a quit. Those start on My Location, which is nil here.
    func placeID(inLaunch current: UUID = Self.thisLaunch) -> PlaceID? {
        launch == current ? place.map(PlaceID.init(rawValue:)) : nil
    }
}
