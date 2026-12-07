import SwiftUI

/// How a weather icon moves, chosen by its symbol.
enum IconMotion: Equatable {
    case spin, rain, snow, pulse

    init(symbolName: String) {
        switch symbolName {
        case "sun.max.fill": self = .spin
        case "cloud.rain.fill", "cloud.drizzle.fill", "cloud.heavyrain.fill": self = .rain
        case "snow", "cloud.snow.fill", "wind.snow": self = .snow
        default: self = .pulse
        }
    }
}

/// Where one particle is at one moment, relative to the icon's centre.
struct ParticleFrame: Equatable {
    var x: CGFloat
    var y: CGFloat
    var opacity: Double
    var scale: CGFloat = 1
    var rotation: Angle = .zero
    /// Point size; used by snowflakes.
    var size: CGFloat = 0
}

/// The icon's animation as pure functions of time. Nothing is scheduled or stored: each frame
/// is computed from the clock, so nothing can pile up or loop on the main thread.
enum IconAnimation {
    static let spinPeriod: TimeInterval = 20
    static let pulsePeriod: TimeInterval = 3

    static func spinAngle(at time: TimeInterval) -> Angle {
        .degrees(fraction(time / spinPeriod) * 360)
    }

    /// 0 at rest, 1 at the peak of the pulse; eases in and out.
    static func pulse(at time: TimeInterval) -> Double {
        (1 - cos(2 * .pi * time / pulsePeriod)) / 2
    }

    /// Drop `index` falls for the first 60% of its cycle and is hidden for the rest.
    static func rainDrop(_ index: Int, at time: TimeInterval, iconSize: CGFloat, fallHeight: CGFloat) -> ParticleFrame {
        let period = 1.0 + 0.6 * noise(index, 1)
        let x = CGFloat(noise(index, 3) * 2 - 1) * iconSize / 3
        let cycle = fraction(time / period + noise(index, 2))
        let falling = 0.6
        guard cycle < falling else { return ParticleFrame(x: x, y: fallHeight, opacity: 0) }
        let progress = cycle / falling
        let opacity = progress < 0.3 ? progress / 0.3 : (1 - progress) / 0.7
        return ParticleFrame(x: x, y: -5 + CGFloat(progress) * (fallHeight + 5), opacity: opacity)
    }

    /// Flake `index` drifts down for its whole cycle, swaying, turning and shrinking a little.
    static func snowFlake(_ index: Int, at time: TimeInterval, iconSize: CGFloat, fallHeight: CGFloat) -> ParticleFrame {
        let period = 2.5 + 2.5 * noise(index, 1)
        let progress = fraction(time / period + noise(index, 2))
        let p = CGFloat(progress)
        let startX = CGFloat(noise(index, 3) * 2 - 1) * iconSize / 1.8
        let sway = CGFloat(noise(index, 4) * 2 - 1) * 20
        let spin = (noise(index, 5) * 2 - 1) * 270
        let opacity = progress < 0.4 ? 0.9 * progress / 0.4 : 0.9 * (1 - progress) / 0.6
        return ParticleFrame(
            x: startX + sway * p,
            y: -15 + p * (fallHeight + 15),
            opacity: opacity,
            scale: CGFloat(0.6 + 0.7 * noise(index, 6)) * (1 - 0.2 * p),
            rotation: .degrees(spin * progress),
            size: CGFloat(8 + 7 * noise(index, 7))
        )
    }

    static func fraction(_ value: Double) -> Double { value - value.rounded(.down) }

    /// A fixed value in 0..<1 for each (index, salt): particles differ but never change between frames.
    static func noise(_ index: Int, _ salt: Int) -> Double {
        var z = UInt64(truncatingIfNeeded: index &* 7_919 &+ salt) &+ 0x9E37_79B9_7F4A_7C15
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return Double(z >> 11) / Double(UInt64(1) << 53)
    }
}

struct AnimatedWeatherIconView: View {
    let symbolName: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let rainDrops = 7
    private let snowFlakes = 10
    /// Area below the icon for particles to fall through.
    private let fallHeight: CGFloat = 60
    private let iconSize: CGFloat = 70

    var body: some View {
        let motion = IconMotion(symbolName: symbolName)
        Group {
            if reduceMotion {
                baseImage
            } else {
                // Each frame is drawn from the clock; no state changes and no callbacks between frames.
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                    frame(motion, at: context.date.timeIntervalSinceReferenceDate)
                }
            }
        }
        .frame(width: iconSize * 1.5, height: iconSize + fallHeight)
    }

    private var baseImage: some View {
        Image(systemName: symbolName)
            .font(.system(size: iconSize))
            .symbolRenderingMode(.multicolor)
    }

    @ViewBuilder
    private func frame(_ motion: IconMotion, at time: TimeInterval) -> some View {
        switch motion {
        case .spin:
            baseImage.rotationEffect(IconAnimation.spinAngle(at: time))
        case .pulse:
            let pulse = IconAnimation.pulse(at: time)
            baseImage
                .scaleEffect(1 + 0.1 * pulse)
                .opacity(1 - 0.2 * pulse)
        case .rain:
            ZStack {
                baseImage
                ForEach(0..<rainDrops, id: \.self) { index in
                    let drop = IconAnimation.rainDrop(index, at: time, iconSize: iconSize, fallHeight: fallHeight)
                    Capsule()
                        .fill(LinearGradient(colors: [.blue.opacity(0.8), .blue.opacity(0.3)],
                                             startPoint: .top, endPoint: .bottom))
                        .frame(width: 2.5, height: 12)
                        .offset(x: drop.x, y: drop.y)
                        .opacity(drop.opacity)
                }
            }
        case .snow:
            ZStack {
                baseImage
                ForEach(0..<snowFlakes, id: \.self) { index in
                    let flake = IconAnimation.snowFlake(index, at: time, iconSize: iconSize, fallHeight: fallHeight)
                    Image(systemName: "snowflake")
                        .font(.system(size: flake.size))
                        .foregroundStyle(.white.opacity(0.9))
                        .offset(x: flake.x, y: flake.y)
                        .opacity(flake.opacity)
                        .scaleEffect(flake.scale)
                        .rotationEffect(flake.rotation)
                }
            }
        }
    }
}

// MARK: - Previews

#Preview("Sunny (Rotating)", traits: .sizeThatFitsLayout) {
    VStack {
        Text("Sunny (Rotating):").font(.headline)
        AnimatedWeatherIconView(symbolName: "sun.max.fill")
    }
    .padding()
    .background(Color.blue.opacity(0.2))
}

#Preview("Rainy (Particles)", traits: .sizeThatFitsLayout) {
    VStack {
        Text("Rainy (Particles):").font(.headline)
        AnimatedWeatherIconView(symbolName: "cloud.rain.fill")
    }
    .padding()
    .background(Color.blue.opacity(0.2))
}

#Preview("Snowy (Particles)", traits: .sizeThatFitsLayout) {
    VStack {
        Text("Snowy (Particles):").font(.headline)
        AnimatedWeatherIconView(symbolName: "snow")
    }
    .padding()
    .background(Color.blue.opacity(0.2))
}

#Preview("Windy (Pulsing)", traits: .sizeThatFitsLayout) {
    VStack {
        Text("Windy (Pulsing):").font(.headline)
        AnimatedWeatherIconView(symbolName: "wind")
    }
    .padding()
    .background(Color.blue.opacity(0.2))
}

#Preview("All Weather Icons", traits: .sizeThatFitsLayout) {
    ScrollView {
        VStack(spacing: 30) {
            Group {
                Text("Sunny (Rotating):").font(.headline)
                AnimatedWeatherIconView(symbolName: "sun.max.fill")
                Divider()
                Text("Rainy (Particles):").font(.headline)
                AnimatedWeatherIconView(symbolName: "cloud.rain.fill")
                Divider()
                Text("Snowy (Particles):").font(.headline)
                AnimatedWeatherIconView(symbolName: "snow")
                Divider()
                Text("Windy (Pulsing):").font(.headline)
                AnimatedWeatherIconView(symbolName: "wind")
                Divider()
                Text("Cloudy (Pulsing):").font(.headline)
                AnimatedWeatherIconView(symbolName: "cloud.fill")
            }
            .padding()
        }
    }
    .frame(height: 800)
    .background(Color.blue.opacity(0.2))
}
