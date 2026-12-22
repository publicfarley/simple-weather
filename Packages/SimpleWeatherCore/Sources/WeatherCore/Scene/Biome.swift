/// The kind of scenery shown behind a place's weather.
public enum Biome: Equatable, Sendable, CaseIterable {
    case coast, mountains, desert, city, prairie
}

/// Scenery for every 0.1 degree cell of the world, row by row from the north pole and the
/// antimeridian. The app target decodes the grid; construction fails if the data is invalid.
public struct BiomeGrid: Sendable {
    public static let columns = 3600
    public static let rows = 1800

    /// What each cell code means, in code order. Matches `prototypes/weather-backgrounds/tools/build_biome_map.py`.
    private static let codes: [Biome] = [.prairie, .coast, .mountains, .desert, .city]

    private let cells: [UInt8]

    /// `cells` holds one code (0...4) per cell.
    public init?(cells: [UInt8]) {
        guard cells.count == Self.columns * Self.rows,
              let highest = cells.max(), Int(highest) < Self.codes.count
        else { return nil }
        self.cells = cells
    }

    public func biome(at coordinate: Coordinate) -> Biome {
        // The south pole and the 180 degree meridian sit on the grid's far edges.
        let row = min(Self.rows - 1, Int((90 - coordinate.latitude) * 10))
        let column = Int((coordinate.longitude + 180) * 10) % Self.columns
        return Self.codes[Int(cells[row * Self.columns + column])]
    }
}
