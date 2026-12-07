import SwiftUI

/// Where one star is at one moment, for a view of a given size.
struct StarFrame: Equatable {
    var position: CGPoint
    var diameter: CGFloat
    var opacity: Double
}

/// Stars flying outward from the centre, as a pure function of time. Each star repeats a
/// cycle from near the centre to the far corner; nothing is stored between frames.
enum Starfield {
    static let starCount = 100

    static func star(_ index: Int, at time: TimeInterval, in size: CGSize) -> StarFrame {
        let noise = { IconAnimation.noise(index, $0 + 100) }
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let maxDistance = hypot(size.width / 2, size.height / 2)
        let startRadius = noise(1) * Double(min(size.width, size.height)) * 0.1
        let speed = 20 + 40 * noise(2)                       // points per second
        let travel = max(Double(maxDistance) - startRadius, 1)
        let lifetime = travel / speed
        let progress = IconAnimation.fraction(time / lifetime + noise(3))
        let radius = startRadius + progress * travel
        let angle = 2 * Double.pi * noise(4)

        // Fade out over the last 30% of the way to the corner.
        let fadeStart = 0.7 * Double(maxDistance)
        let fade = radius > fadeStart ? max(0, 1 - (radius - fadeStart) / (0.3 * Double(maxDistance))) : 1
        return StarFrame(
            position: CGPoint(x: center.x + CGFloat(cos(angle) * radius), y: center.y + CGFloat(sin(angle) * radius)),
            diameter: CGFloat(2 + 4 * noise(5) + 0.6 * progress * lifetime),   // grows as it nears
            opacity: (0.2 + 0.8 * noise(6)) * fade
        )
    }
}

struct StarfieldView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, size in
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black))
                for index in 0..<Starfield.starCount {
                    let star = Starfield.star(index, at: time, in: size)
                    let rect = CGRect(x: star.position.x - star.diameter / 2, y: star.position.y - star.diameter / 2,
                                      width: star.diameter, height: star.diameter)
                    context.opacity = star.opacity
                    context.fill(Path(ellipseIn: rect), with: .color(.white))
                }
            }
        }
    }
}

#Preview {
    StarfieldView()
        .frame(width: 300, height: 500)
}
