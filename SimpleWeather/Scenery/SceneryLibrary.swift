import Dispatch
import Observation
import OSLog
import WeatherCore

/// Keeps what backgrounds need ready, so one can appear at once. The app owns a single library.
/// A class because it owns GPU memory that every background shares;
/// observable only so that it can go in the environment.
@MainActor
@Observable
final class SceneryLibrary {
    private let loadPlate: @Sendable (Biome) async throws -> SceneryPlate
    @ObservationIgnored private var engine: Task<BackgroundEngine, any Error>?
    @ObservationIgnored private var grid: Task<BiomeGrid, any Error>?
    @ObservationIgnored private var plates: [Biome: Task<PlateTextures, any Error>] = [:]
    /// The scenery of the person's places.
    @ObservationIgnored private var needed: Set<Biome> = []

    init(loadPlate: @escaping @Sendable (Biome) async throws -> SceneryPlate = { try await SceneryPlate.load($0) }) {
        self.loadPlate = loadPlate
    }

    func biome(at coordinate: Coordinate) async throws -> Biome {
        let task = grid ?? Task { try await BiomeGrid.load() }
        grid = task
        do { return try await task.value.biome(at: coordinate) } catch {
            grid = nil
            throw error
        }
    }

    /// A new renderer, at once if its scenery is ready.
    func renderer(for biome: Biome) async throws -> BackgroundRenderer {
        try await BackgroundRenderer(engine: loadedEngine(), plate: plate(for: biome))
    }

    /// Loads the scenery of these places, in order, and releases the rest.
    func prepare(for coordinates: [Coordinate]) async {
        do {
            var biomes: [Biome] = []
            for coordinate in coordinates {
                let biome = try await biome(at: coordinate)
                if !biomes.contains(biome) { biomes.append(biome) }
            }
            // The places changed again; the newer call decides what to keep.
            guard !Task.isCancelled else { return }
            needed = Set(biomes)
            releaseUnneeded()
            await load(biomes)
        } catch { log(error) }
    }

    /// Loads every kind of scenery, for trying them out. Follow with `releaseUnneeded()`.
    func prepareAll() async { await load(Biome.allCases) }

    /// Frees scenery that no place uses.
    func releaseUnneeded() { plates = plates.filter { needed.contains($0.key) } }

    /// Frees all scenery but what is on screen whenever memory runs low. It loads again when next shown.
    func releaseOnMemoryWarnings() async {
        for await _ in Self.memoryWarnings() { plates = [:] }
    }

    private func load(_ biomes: [Biome]) async {
        // One at a time: decoding is serial anyway, and this lets a scene that is wanted now go next.
        for biome in biomes where !Task.isCancelled {
            do { _ = try await plate(for: biome) } catch { log(error) }
        }
    }

    private func loadedEngine() async throws -> BackgroundEngine {
        let task = engine ?? Task { try await BackgroundEngine.load() }
        engine = task
        do { return try await task.value } catch {
            engine = nil
            throw error
        }
    }

    private func plate(for biome: Biome) async throws -> PlateTextures {
        let task = plates[biome] ?? Task { try await PlateTextures.load(loadPlate(biome), engine: loadedEngine()) }
        plates[biome] = task
        do { return try await task.value } catch {
            plates[biome] = nil
            throw error
        }
    }

    private static func memoryWarnings() -> AsyncStream<Void> {
        AsyncStream { continuation in
            let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
            source.setEventHandler { continuation.yield() }
            continuation.onTermination = { _ in source.cancel() }
            source.activate()
        }
    }

    private func log(_ error: any Error) {
        Logger(subsystem: "SimpleWeather", category: "Background").error("Scenery not prepared: \(error)")
    }
}
