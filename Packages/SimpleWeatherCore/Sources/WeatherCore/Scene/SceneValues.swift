import Foundation

/// Everything the background renderer needs, as one plain value. The shaders read only this and
/// the clock. Directions are unit vectors in the camera's frame: x right, y up, z forward.
public struct SceneValues: Equatable, Sendable {
    public enum PlateSide: Equatable, Sendable { case left, right }

    /// Degrees above the horizon.
    public let sunElevation: Double
    /// 0 by day, 1 at full night.
    public let night: Double
    public let sunDirection: SIMD3<Double>
    public let moonDirection: SIMD3<Double>
    /// Direction of whichever of the sun or moon lights the scene.
    public let lightDirection: SIMD3<Double>
    /// Linear RGB.
    public let lightColor: SIMD3<Double>
    /// Which side the scenery plate is lit from.
    public let plateSide: PlateSide
    /// Weights for the plate's baked sun heights of 3, 14 and 26 degrees.
    public let plateWeights: SIMD3<Double>
    public let exposure: Double
    public let weather: SceneWeather
    public let biome: Biome
    /// How much water gathers on the glass in front of the scene. Light rain leaves it clear.
    public var glass: Double { smoothstep(0.35, 1, weather.rain) }

    public init(weather: SceneWeather, latitude: Double, time: SolarTime, biome: Biome) {
        let elevation = Sun.elevation(latitude: latitude, at: time)
        let night = smoothstep(-4, -10, elevation)
        // Simplification: the moon is always full and opposite the sun.
        let moonElevation = clamp(-elevation, 0, 38)
        let sunAngle = (time.hour - 12) * 15
        let moonAngle = (time.hour < 12 ? time.hour : time.hour - 24) * 15
        let moonDirection = Self.direction(elevation: moonElevation, hourAngle: moonAngle)
        let isMoonlit = night > 0.5

        sunElevation = elevation
        self.night = night
        sunDirection = Self.direction(elevation: elevation, hourAngle: sunAngle)
        self.moonDirection = moonDirection
        lightDirection = isMoonlit ? moonDirection : Self.direction(elevation: max(elevation, 1), hourAngle: sunAngle)
        lightColor = isMoonlit ? SIMD3(0.60, 0.74, 1) * 0.10 * night : Self.sunlight(elevation: elevation) * 20
        plateSide = (isMoonlit ? moonAngle : sunAngle) < 0 ? .left : .right
        plateWeights = Self.plateWeights(elevation: isMoonlit ? max(moonElevation, 12) : elevation)
        // Eyes adapt: dusk and night are brightened, but night stays darker than day.
        exposure = exp(mix(log(0.16), log(5), smoothstep(14, -11, elevation)))
        self.weather = weather
        self.biome = biome
    }

    static func plateWeights(elevation: Double) -> SIMD3<Double> {
        let low = clamp((elevation - 3) / 11, 0, 1)
        let high = clamp((elevation - 14) / 12, 0, 1)
        return SIMD3(1 - low, low * (1 - high), high)
    }

    /// The camera pans to keep a low sun in view, so elevation is real but the compass direction
    /// is not: the sun rises on the left and sets on the right, within 9 degrees of center.
    private static func direction(elevation: Double, hourAngle: Double) -> SIMD3<Double> {
        let azimuth = clamp(hourAngle / 90, -1, 1) * 9 * .pi / 180
        let elevation = elevation * .pi / 180
        return SIMD3(sin(azimuth) * cos(elevation), sin(elevation), cos(azimuth) * cos(elevation))
    }

    /// Sunlight color left after crossing the atmosphere. The sky shader must use the same coefficients.
    private static func sunlight(elevation: Double) -> SIMD3<Double> {
        let height = max(elevation, 0)
        let airMass = 1 / (sin(height * .pi / 180) + 0.15 * pow(height + 3.885, -1.253))
        // Rayleigh + Mie + ozone, for red, green and blue.
        let depth = SIMD3(0.0464, 0.108, 0.265) + 0.0053 + SIMD3(0.010, 0.028, 0.0013)
        let fade = smoothstep(-3, 1.5, elevation)
        return SIMD3(exp(-depth.x * airMass), exp(-depth.y * airMass), exp(-depth.z * airMass)) * fade
    }
}

private func clamp(_ value: Double, _ low: Double, _ high: Double) -> Double { min(high, max(low, value)) }

private func mix(_ start: Double, _ end: Double, _ amount: Double) -> Double { start + (end - start) * amount }

/// 0 at `start`, 1 at `end`, eased at both ends. `start` may be the larger of the two.
private func smoothstep(_ start: Double, _ end: Double, _ value: Double) -> Double {
    let progress = clamp((value - start) / (end - start), 0, 1)
    return progress * progress * (3 - 2 * progress)
}
