public enum UVCategory: String, Equatable, Sendable {
    case low = "Low", moderate = "Moderate", high = "High", veryHigh = "Very High", extreme = "Extreme"

    /// WHO exposure categories. Negative values are treated as low.
    public init(index: Int) {
        switch index {
        case ..<3: self = .low
        case 3...5: self = .moderate
        case 6...7: self = .high
        case 8...10: self = .veryHigh
        default: self = .extreme
        }
    }
}
