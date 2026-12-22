import Foundation

/// How far the live background has moved.
public struct SceneClock: Equatable, Sendable {
    /// Kilometers of cloud drift for each meter per second of wind and second of time. Slower than
    /// life: a picture of the sky should not race behind text.
    static let driftRate = SIMD2(0.0035, 0.0012)

    /// Seconds. Starts where the prototype does.
    public private(set) var time = 40.0
    /// How far the wind has carried the clouds.
    public private(set) var drift = SIMD2(0.0, 0.0)

    public init() {}

    /// A long gap, such as time in the background, counts as a tenth of a second, so nothing jumps.
    public mutating func advance(by seconds: Double, windSpeed: Double) {
        let step = min(0.1, max(0, seconds))
        time += step
        drift += Self.driftRate * windSpeed * step
    }
}

/// A flash of lightning: a soft double pulse, at most one strike every 7 seconds. It must never strobe.
public struct Lightning: Equatable, Sendable {
    private static let interval = 7.0

    /// 0 when dark.
    public let brightness: Double
    /// Where it strikes on the screen, from the bottom left, 0...1.
    public let position: SIMD2<Double>

    /// `time` is the scene clock's; `strength` is how stormy the weather is, 0...1.
    public init(time: Double, strength: Double) {
        let slot = (time / Self.interval).rounded(.down)
        // Looks random, but the same moment always gives the same strike.
        let random = abs(sin(slot * 127.1) * 43758.5).truncatingRemainder(dividingBy: 1)
        let age = time - slot * Self.interval - 1 - random * 4
        position = SIMD2(0.15 + 0.7 * random, 0.5 + 0.4 * (random * 7.3).truncatingRemainder(dividingBy: 1))
        brightness = (0 ... 1.4).contains(age)
            ? strength * 1.6 * min(1, age / 0.06) * (exp(-age * 5) + 0.6 * exp(-pow((age - 0.42) / 0.12, 2)))
            : 0
    }
}

/// Decides which part of which cloud picture to draw each frame, and which pictures to show.
///
/// Clouds are too costly to draw whole every frame. Instead a still picture is built up out of
/// sight, an eighth of its tiles at a time, while two finished ones slide with the wind and cross-fade.
public struct CloudSchedule: Equatable, Sendable {
    /// One pass draws every eighth tile.
    public static let tileCount = 8
    /// Two pictures to show and one to draw.
    public static let textureCount = 3
    private static let firstPictureSteps = tileCount * 8
    /// Frames until the first picture is finished: one of eight passes, then two passes each.
    public static let firstPictureFrames = 1 + (firstPictureSteps - tileCount) / 2

    public struct Pass: Equatable, Sendable {
        public let tile: Int
        /// Each round samples the clouds at different depths, so averaging them removes grain.
        public let round: Int
        /// How much of the result to mix in; 1 replaces what was there.
        public let weight: Double
    }

    public struct Frame: Equatable, Sendable {
        /// The picture to draw into, before showing anything.
        public let target: Int
        /// The cloud drift to draw it for.
        public let targetDrift: SIMD2<Double>
        public let passes: [Pass]
        /// The two pictures to show, and how far `to` has faded in.
        public let from: Int
        public let to: Int
        public let mix: Double
        /// How far each has moved since it was drawn.
        public let slideFrom: SIMD2<Double>
        public let slideTo: SIMD2<Double>
    }

    private struct Picture: Equatable {
        let texture: Int
        let drift: SIMD2<Double>
    }

    private struct Shown: Equatable {
        let from: Picture
        let to: Picture
    }

    private var working = 0
    /// Where the picture being drawn belongs. Nil until the first frame after a restart.
    private var workingDrift: SIMD2<Double>?
    /// Nil while the first picture is drawn, which happens on screen.
    private var shown: Shown?
    private var step = 0
    private var steps = firstPictureSteps

    public init() {}

    /// Call when the weather, light or size changes. The next frame redraws the whole picture.
    public mutating func restart() {
        workingDrift = nil
        shown = nil
        step = 0
        steps = Self.firstPictureSteps
    }

    public mutating func frame(drift: SIMD2<Double>, windSpeed: Double) -> Frame {
        let target = Picture(texture: working, drift: workingDrift ?? drift)
        workingDrift = target.drift
        // The first frame covers the whole picture, so no blank or outdated tile is ever shown.
        let count = shown != nil ? 1 : step == 0 ? Self.tileCount : 2
        let passes = (step ..< step + count).map { step in
            let round = step / Self.tileCount
            return Pass(tile: step % Self.tileCount, round: round, weight: 1 / Double(round + 1))
        }
        step += count

        let visible = shown ?? Shown(from: target, to: target)
        let frame = Frame(target: target.texture, targetDrift: target.drift, passes: passes,
                          from: visible.from.texture, to: visible.to.texture,
                          mix: shown == nil ? 0 : Double(step) / Double(steps),
                          slideFrom: drift - visible.from.drift, slideTo: drift - visible.to.drift)
        if step == steps { startNext(after: target, drift: drift, windSpeed: windSpeed) }
        return frame
    }

    /// Shows the finished picture next, and draws the following one for where the wind will have
    /// taken the clouds by its turn.
    private mutating func startNext(after finished: Picture, drift: SIMD2<Double>, windSpeed: Double) {
        let from = shown?.to ?? finished
        shown = Shown(from: from, to: finished)
        working = (0 ..< Self.textureCount).first { $0 != from.texture && $0 != finished.texture } ?? 0
        // Fast clouds change sooner, so they get fewer rounds.
        steps = windSpeed > 6 ? Self.tileCount * 4 : Self.tileCount * 8
        step = 0
        let secondsAhead = 2 * Double(steps) / 30
        workingDrift = drift + SceneClock.driftRate * windSpeed * secondsAhead
    }
}

extension SceneValues {
    /// Whether the renderer can draw this scene yet. Snow and the sea are not ported.
    public var isSupported: Bool {
        weather.snow == 0 && biome != .coast && biome != .city
    }

    /// Whether cloud pictures drawn for `previous` are wrong for this scene. Otherwise the next
    /// picture takes on the change by itself.
    public func needsNewClouds(after previous: SceneValues) -> Bool {
        let sameLook = weather.cloudCover == previous.weather.cloudCover && weather.darkness == previous.weather.darkness
            && weather.fog == previous.weather.fog && biome == previous.biome
        // About 4 degrees: more than ten minutes of sun, less than a different time of day.
        let sameLight = (lightDirection * previous.lightDirection).sum() > 0.9975
        return !(sameLook && sameLight)
    }
}
