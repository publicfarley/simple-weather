import Foundation

/// One of the app's windows. The iPhone app has a single one.
public struct WindowID: Hashable, Sendable {
    public let rawValue: UUID
    public init(rawValue: UUID) { self.rawValue = rawValue }
}

/// What belongs to one window alone; forecasts, saved places and the location are shared by all.
public struct WindowState: Equatable, Sendable {
    /// The place the person chose here. Nil follows the default: My Location, then the first saved place.
    public var selection: PlaceID?
    public var search = SearchFeature.State()

    public init(selection: PlaceID? = nil) { self.selection = selection }
}
