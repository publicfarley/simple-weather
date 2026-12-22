import Testing
@testable import WeatherCore

private func isClose(_ actual: SIMD2<Double>, _ expected: SIMD2<Double>) -> Bool {
    abs(actual.x - expected.x) < 1e-9 && abs(actual.y - expected.y) < 1e-9
}

@Suite("Scene clock")
struct SceneClockTests {
    @Test("the wind carries the clouds")
    func drift() {
        var clock = SceneClock()
        clock.advance(by: 0.05, windSpeed: 4)
        clock.advance(by: 0.05, windSpeed: 10)
        #expect(abs(clock.time - 40.1) < 1e-9)
        #expect(isClose(clock.drift, SIMD2(0.7 * 0.0035, 0.7 * 0.0012)))
    }

    @Test("a long pause moves it no more than a tenth of a second, and time never runs back", arguments: [(3600.0, 40.1), (-5, 40)])
    func pause(seconds: Double, time: Double) {
        var clock = SceneClock()
        clock.advance(by: seconds, windSpeed: 4)
        #expect(abs(clock.time - time) < 1e-9)
        #expect(isClose(clock.drift, SIMD2(0.0035, 0.0012) * 4 * (time - 40)))
    }
}

@Suite("Lightning")
struct LightningTests {
    private static let strikes: [(time: Double, brightness: Double, position: SIMD2<Double>)] = [
        (44.9988, 0, SIMD2(0.5085375574, 0.7956138111)),
        (45.0788, 0.5510808748, SIMD2(0.5085375574, 0.7956138111)),
        (45.4688, 0.9247332794, SIMD2(0.5085375574, 0.7956138111)),
        (46.5488, 0, SIMD2(0.5085375574, 0.7956138111)),
        (52.4289, 0.9482059494, SIMD2(0.5645596523, 0.6293059784)),
        (701.8352, 0.5514110901, SIMD2(0.2909038541, 0.6877703628))
    ]

    @Test("strikes when and where the prototype's does", arguments: strikes)
    func matchesPrototype(time: Double, brightness: Double, position: SIMD2<Double>) {
        let lightning = Lightning(time: time, strength: 0.8)
        #expect(abs(lightning.brightness - brightness) < 1e-6)
        #expect(abs(lightning.position.x - position.x) < 1e-6 && abs(lightning.position.y - position.y) < 1e-6)
    }

    @Test("without a storm it never strikes")
    func calm() {
        #expect((0 ..< 1000).allSatisfy { Lightning(time: 40 + Double($0) / 30, strength: 0).brightness == 0 })
    }

    @Test("it never strobes: each 7 seconds has at most two pulses")
    func pulses() {
        for slot in 6 ..< 60 {
            let levels = (0 ..< 700).map { Lightning(time: Double(slot * 7) + Double($0) / 100, strength: 1).brightness }
            let peaks = (1 ..< 699).filter { levels[$0] > levels[$0 - 1] && levels[$0] >= levels[$0 + 1] }
            #expect((1 ... 2).contains(peaks.count))
        }
    }
}

@Suite("Water on the glass")
struct GlassTests {
    @Test("gathers only in steady rain", arguments: [(0.0, 0.0), (0.25, 0), (0.45, 0.0637232590), (0.8, 0.7742375967), (1, 1)])
    func glass(rain: Double, expected: Double) {
        let weather = SceneWeather(cloudCover: 1, darkness: 0.5, fog: 0.3, rain: rain, windSpeed: 5)
        let values = SceneValues(weather: weather, latitude: 45, time: SolarTime(dayOfYear: 172, hour: 15), biome: .prairie)
        #expect(abs(values.glass - expected) < 1e-6)
    }
}

@Suite("Cloud schedule")
struct CloudScheduleTests {
    /// Frames at 30 fps in a steady wind.
    private func run(_ schedule: inout CloudSchedule, frames: Int, windSpeed: Double = 4, from start: Int = 0) -> [(drift: SIMD2<Double>, frame: CloudSchedule.Frame)] {
        (start ..< start + frames).map { index in
            let drift = SIMD2(0.0035, 0.0012) * windSpeed * Double(index) / 30
            return (drift, schedule.frame(drift: drift, windSpeed: windSpeed))
        }
    }

    @Test("the first picture covers the screen in one frame, then takes 64 passes in any wind", arguments: [1.0, 6, 16])
    func firstPicture(windSpeed: Double) {
        var schedule = CloudSchedule()
        let frames = run(&schedule, frames: 29, windSpeed: windSpeed).map(\.frame)

        #expect(frames[0].passes.map(\.tile).sorted() == Array(0 ..< 8))
        #expect(frames.dropFirst().allSatisfy { $0.passes.count == 2 })
        let passes = frames.flatMap(\.passes)
        for tile in 0 ..< 8 {
            #expect(passes.filter { $0.tile == tile }.map(\.weight) == (1 ... 8).map { 1 / Double($0) })
            #expect(passes.filter { $0.tile == tile }.map(\.round) == Array(0 ..< 8))
        }
        #expect(frames.allSatisfy { $0.from == $0.target && $0.to == $0.target && $0.mix == 0 })
    }

    @Test("later pictures are drawn out of sight, one pass a frame, fading in to exactly 1", arguments: [(4.0, 64), (6, 64), (6.1, 32)])
    func laterPictures(windSpeed: Double, steps: Int) {
        var schedule = CloudSchedule()
        _ = run(&schedule, frames: 29, windSpeed: windSpeed)
        for cycle in 0 ..< 4 {
            let frames = run(&schedule, frames: steps, windSpeed: windSpeed, from: 29 + cycle * steps).map(\.frame)
            #expect(frames.allSatisfy { $0.target != $0.from && $0.target != $0.to })
            #expect(Set(frames.map(\.target)).count == 1)
            #expect(frames.map(\.mix) == (1 ... steps).map { Double($0) / Double(steps) })
            let passes = frames.flatMap(\.passes)
            #expect(passes.map(\.tile) == (0 ..< steps).map { $0 % 8 })
            #expect(passes.map(\.weight) == (0 ..< steps).map { 1 / Double($0 / 8 + 1) })
        }
    }

    @Test("what is on screen carries on through a swap, sliding with the wind")
    func swaps() {
        var schedule = CloudSchedule()
        let frames = run(&schedule, frames: 29 + 64 * 3)
        for swap in [29, 29 + 64, 29 + 128] {
            let before = frames[swap - 1], after = frames[swap]
            #expect(after.frame.from == before.frame.to)
            #expect(isClose(after.frame.slideFrom - before.frame.slideTo, after.drift - before.drift))
        }
        // A picture's slide is how far the wind has moved since the place it was drawn for.
        let drawn = frames[29 + 10].frame, shown = frames[29 + 64 + 5]
        #expect(shown.frame.to == drawn.target)
        #expect(isClose(shown.frame.slideTo, shown.drift - drawn.targetDrift))
    }

    @Test("a picture is drawn for where the wind will be when it is shown", arguments: [(4.0, 64.0), (10, 32)])
    func ahead(windSpeed: Double, steps: Double) {
        var schedule = CloudSchedule()
        let frames = run(&schedule, frames: 30, windSpeed: windSpeed)
        #expect(isClose(frames[29].frame.targetDrift, frames[28].drift + SIMD2(0.0035, 0.0012) * windSpeed * 2 * steps / 30))
    }

    @Test("a change of wind waits for the next picture")
    func windChange() {
        var schedule = CloudSchedule()
        _ = run(&schedule, frames: 29 + 10, windSpeed: 4)
        let rest = run(&schedule, frames: 54, windSpeed: 16).map(\.frame)
        #expect(rest.last?.mix == 1)
        #expect(run(&schedule, frames: 32, windSpeed: 16).last?.frame.mix == 1)
    }

    @Test("a restart covers the picture it shows at once, wherever it happens", arguments: [0, 1, 10, 28, 29, 30, 60, 93, 100])
    func restart(after count: Int) {
        var schedule = CloudSchedule()
        _ = run(&schedule, frames: count)
        schedule.restart()
        let drift = SIMD2(3.0, 1.0)
        let frame = schedule.frame(drift: drift, windSpeed: 4)
        #expect(frame.passes.map(\.tile).sorted() == Array(0 ..< 8))
        #expect(frame.passes.allSatisfy { $0.weight == 1 })
        #expect(frame.from == frame.target && frame.to == frame.target)
        #expect(frame.targetDrift == drift && frame.slideFrom == .zero && frame.slideTo == .zero)
        #expect(schedule.frame(drift: drift, windSpeed: 4).passes.count == 2)
    }
}

@Suite("Supported scenes")
struct SupportedSceneTests {
    private static let drawn: [SceneWeather] = [
        .clear, .partlyCloudy, .overcast, .fog, .rain, .heavyRain, .thunderstorm,
        SceneWeather(cloudCover: 0.46, darkness: 0.1, fog: 0.06, rain: 0.45, windSpeed: 4)
    ]
    private static let snowy: [SceneWeather] = [
        .snow, .blizzard, SceneWeather(cloudCover: 0.9, darkness: 0.3, fog: 0.42, rain: 0.25, snow: 0.25, windSpeed: 3)
    ]

    private func isSupported(_ weather: SceneWeather, _ biome: Biome) -> Bool {
        SceneValues(weather: weather, latitude: 45, time: SolarTime(dayOfYear: 172, hour: 15), biome: biome).isSupported
    }

    @Test("dry weather, rain and storms are drawn where there is no sea", arguments: drawn)
    func drawnWeather(weather: SceneWeather) {
        for biome in [Biome.mountains, .desert, .prairie] { #expect(isSupported(weather, biome)) }
        for biome in [Biome.coast, .city] { #expect(!isSupported(weather, biome)) }
    }

    @Test("snow is not drawn yet", arguments: snowy)
    func snowyWeather(weather: SceneWeather) {
        for biome in Biome.allCases { #expect(!isSupported(weather, biome)) }
    }
}

@Suite("When clouds start again")
struct NewCloudsTests {
    private func scene(_ weather: SceneWeather = .partlyCloudy, hour: Double = 15, biome: Biome = .mountains) -> SceneValues {
        SceneValues(weather: weather, latitude: 51, time: SolarTime(dayOfYear: 172, hour: hour), biome: biome)
    }

    @Test("the sun's ordinary drift and a change of wind leave the clouds alone")
    func small() {
        let windier = SceneWeather(cloudCover: 0.46, darkness: 0.10, fog: 0.06, windSpeed: 9)
        #expect(!scene().needsNewClouds(after: scene()))
        #expect(!scene(hour: 15 + 1.0 / 60).needsNewClouds(after: scene()))
        #expect(!scene(hour: 15 + 10.0 / 60).needsNewClouds(after: scene()))
        #expect(!scene(windier).needsNewClouds(after: scene()))
    }

    @Test("new weather, another kind of place or a jump in the light starts them again")
    func large() {
        #expect(scene(.overcast).needsNewClouds(after: scene()))
        #expect(scene(biome: .desert).needsNewClouds(after: scene()))
        #expect(scene(hour: 17).needsNewClouds(after: scene()))
        #expect(scene(hour: 23).needsNewClouds(after: scene()))
    }
}
