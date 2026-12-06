import Foundation

/// A place's name parts. Replaces `formatLocationName` and the navigation-title splitting.
public struct PlaceName: Hashable, Sendable {
    public let locality: String?
    public let region: String?
    public let country: String?

    public init(locality: String? = nil, region: String? = nil, country: String? = nil) {
        self.locality = locality
        self.region = region
        self.country = country
    }

    public static let unknownDisplay = "Unknown Location"

    /// "Toronto, ON, Canada", or "Unknown Location" when every part is missing.
    public var display: String {
        let parts = [locality, region, country].compactMap { $0 }
        return parts.isEmpty ? Self.unknownDisplay : parts.joined(separator: ", ")
    }

    /// Navigation title: the first component of `display`.
    public var short: String { Self.short(fromDisplay: display) }

    /// Same rule for names that are already stored as a joined string.
    public static func short(fromDisplay name: String) -> String {
        name.split(separator: ",", omittingEmptySubsequences: false).first.map(String.init) ?? name
    }

    /// Everything after the first component: "Mumbai, MH, India" gives "MH, India"; "Lisbon" gives "".
    public static func detail(fromDisplay name: String) -> String {
        name.split(separator: ",", omittingEmptySubsequences: false).dropFirst()
            .map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: ", ")
    }
}
