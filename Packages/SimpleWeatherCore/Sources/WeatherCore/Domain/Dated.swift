import Foundation

/// Anything positioned in time. The app's forecast structs conform so the windowing rules stay generic.
public protocol Dated {
    var date: Date { get }
}

/// Anything carrying a precipitation chance in 0...1.
public protocol HasPrecipitationChance {
    var precipitationChance: Double { get }
}
